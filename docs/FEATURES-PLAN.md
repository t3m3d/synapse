# Synapse Feature Plan — Saved Sessions & Workspaces, Vault, Torrents, PWAs, PGP

**Date:** 2026-12-10
**Owner:** Brian Keith Thompson
**Repo:** `/Users/t3m3d/Documents/GitHub/synapse` (Synapse original source GPL-3.0; Gecko MPL-2.0)
**Status:** Plan — no code written yet. This document is the single source of truth for the work below. If this document and any other doc disagree, this document wins. If a decision here turns out to be technically impossible, stop, write down what blocked it, and ask Brian — do not silently substitute a different design.

**Scope:** exactly five features, numbered as in the original recommendation list:

- **F1** — Saved sessions and real workspaces
- **F3** — Krypton Vault built in (local-only password manager)
- **F4** — Native torrents via Orbit
- **F5** — PWAs, properly (install a site as an app)
- **F8** — PGP in the browser (decrypt + verify, webmail and any page)

Features 2, 6, and 7 from the recommendation list (per-tab routing display, local AI, hotkeys/command palette) are **not** in this plan. Do not build them as part of this work.

**Build order:** Phase 0 → F1 → F3 → F8 → F4 → F5.
Rationale: F8 stores private keys in the Vault, so F3 must land before F8. F4 and F5 are independent of the others and go last so the shared foundation is proven first. The numbering (1, 3, 4, 5, 8) is kept from the original list; build order is different and is stated here on purpose.

---

## Part 0 — Decisions already made (do not re-decide, do not re-ask)

These are settled. An agent working this plan must follow them, not invent alternatives.

### 0.1 Architecture pattern — one pattern for all five features

Synapse is a Firefox Desktop source tree plus a Synapse-owned overlay. New product services live in Krypton. The communication shape for every feature in this plan is the one already in the Synapse README and roadmap:

```
Firefox chrome + Gecko + WebExtensions
        |
  bundled, allowlisted Synapse system extension
        |
  one-shot native messaging (JSON framing)
        |
  Krypton policy/service host (per-profile, per-context)
```

Rules that follow from this:

1. **No feature talks to the network from the extension.** All privileged work (vault crypto, torrent engine, PGP, file writes) happens in the Krypton host process.
2. **No feature writes plaintext secrets to disk.** Ever. Secrets live in the Vault envelope or in host memory only.
3. **No cloud account, no sync server, no telemetry in any of these five features.** Sync means a local export/import file, never a server. If a feature seems to need a server, it does not — cut the feature instead.
4. **No AI in this plan.** Do not add an AI assistant, summarizer, or model call to any of these features.

### 0.2 Where code lives

| Area | Location | Notes |
|---|---|---|
| Synapse policy (Krypton) | `synapse/src/core/` | Privacy, navigation, extension policy |
| Versioned engine protocol | `synapse/src/bridge/` | Native-messaging protocol definitions; versioned, see 0.6 |
| Launcher / privacy manager | `synapse/src/control/` | Objective-K launcher, profiles, contexts |
| Platform-specific code | `synapse/src/platform/` | Windows / macOS / Linux specifics |
| Firefox patches | `synapse/overlay/` | Applied to the Firefox checkout by `apply`; never edit the checkout directly |
| Build / orchestration | `synapse/tools/` | KryptScript (`synapse-tool.exe` on Windows, `tools/synapse-macos.sh`, `tools/synapse-linux.sh`) |
| Contract tests | `synapse/tests/` | Krypton-native contract tests; every feature adds tests here |
| Vault format / model / crypto | `krypton-vault/stdlib/vault_format.k`, `vault_model.k`, `vault_crypto_macos.k` | Vault code stays in the `krypton-vault` repo; Synapse consumes it, does not fork it |
| Orbit engine | `orbit/native/` (`engine.rs`, `engine/`, `settings.rs`, `storage.rs`, `src/bin/orbit-engine.rs`) | Engine stays in the `orbit` repo; Synapse spawns and supervises it, does not rewrite it |
| PGP library | GopenPGP **v3.3.0** | Same pinned version iObserver uses, so keys and messages interoperate |

Do not create new top-level directories in the synapse repo without a reason written in the commit message. New feature code goes under the existing `src/core/`, `src/bridge/`, `src/control/` split.

### 0.3 Profiles, identities, contexts — the scoping rule

Synapse already has five privacy contexts (Shield, Private, Tor, I2P, Blackout) and five launcher identities (Personal, Work, School, Creator, Second). Profiles live under `%LOCALAPPDATA%\Synapse\Profiles` (Windows) and `~/Library/Application Support/Synapse/Profiles` (macOS). Profiles are already separated by **both** privacy mode and identity.

The scoping rule for all five features:

- **F1 workspaces/sessions:** scoped to one profile = one (identity, context) pair. A workspace never contains tabs from two contexts. Switching workspace switches the active profile context. There is no cross-context workspace.
- **F3 Vault:** one vault per identity. The vault unlocks per identity, not per context, and stays unlocked across context switches within that identity. It locks on the rules in §3.5.
- **F4 torrents:** Shield context only in v1 (§4.4). Other contexts show "torrents are disabled in this context" with a one-line explanation. No override, no setting to enable it in v1.
- **F5 PWAs:** each installed app is its own profile: Shield context, its own identity named after the app. See §5.3.
- **F8 PGP:** keys are per identity, stored in that identity's Vault. A key is usable in every context of that identity, because decryption is local-only and involves no network.

### 0.4 Privacy gates (release blockers, not nice-to-haves)

- Blackout is currently a **policy contract, not an enforced environment** (per README). None of these five features may claim Blackout enforcement. Features must work correctly in Blackout (local-only operations only) but must not weaken it: no network call from any feature in Blackout, no exceptions.
- Tor and I2P contexts: no direct-network fallback, ever. A feature that cannot work through the context's proxy must refuse with a message, not fall back.
- The torrent engine must never be reachable from a Tor/I2P/Blackout profile (§4.4).
- No feature may add a network request, a DNS lookup, a prefetch, or a background update check. Vault breach-checking (which needs a network service) is explicitly out of scope.
- Every feature's UI must show which context it is operating in, using the same context indicator the browser chrome already uses. Never show a Shield UI inside a Tor profile.

### 0.5 What "local-only" means, concretely

- All data for these features lives under the profile directory for that (identity, context), or under the identity's vault file. No data in a shared location across identities, except the Orbit engine's own device-local JSON settings, which are per-profile in v1.
- Export/import is a file the user saves and carries themselves (JSON, schema-versioned). There is no "sign in to sync."
- Deleting a profile deletes that profile's workspaces, sessions, torrent state, installed apps, and (after confirmation) that identity's vault. Uninstalling an app deletes that app's profile.

### 0.6 Versioned protocol rule

The native-messaging protocol between the system extension and the Krypton host is versioned. It starts at **v1** for this plan. Every message carries `protocol: 1` and a `method` string. A breaking change bumps the version and the host rejects mismatched versions with a clear error instead of guessing. New methods are added; existing methods are never silently redefined. Method names are namespaced by feature: `workspace.*`, `vault.*`, `torrent.*`, `app.*`, `pgp.*`.

### 0.7 Build and test commands (do not invent others)

From the synapse repo root:

- Windows: `dist\synapse-tool.exe doctor | apply | build | run | package | test-core | test-extension`
- macOS: `tools/synapse-macos.sh doctor | test-core | apply | build | run`
- Linux: `tools/synapse-linux.sh build | run | package`

Krypton 2.4+ is required. The compiler is chosen by its `kcc version` banner, not by name (macOS ships an unrelated Kerberos `kcc`). Use `SYNAPSE_KCC` or the gitignored `.synapse-kcc` file at the repo root.

Every feature must ship with Krypton contract tests in `synapse/tests/` and pass `test-core` and `test-extension` before it is considered done.

### 0.8 Spikes (investigate, do not invent)

If any of these turn out to be impossible with the current Gecko base, time-box the investigation to one working session, write the findings into `docs/` (or this plan, as an amendment), and ask Brian. Do not silently design around it.

- **S1.** The exact Gecko mechanism for launching a dedicated profile in a chromeless "app mode" window (§5.3). Confirm what Firefox's existing `-headless`/`--kiosk`/`-chrome` flags can and cannot do before writing the PWA launcher.
- **S2.** Whether GopenPGP v3.3.0 can be driven from the Krypton host process on all three platforms, and what the linking/embedding shape is. If it cannot, the fallback is a small standalone PGP helper binary invoked by the host — decide only after S2 reports.
- **S3.** Whether the Orbit `orbit-engine` bridge protocol (`native/src/bin/orbit-engine.rs`) can be spoken by the Krypton host without changes to the engine. If it needs changes, those changes go in the `orbit` repo, not in Synapse.

---

## Phase 0 — Shared foundation (do first; all five features depend on it)

Do not start any feature until Phase 0 is done and its tests pass. Phase 0 closes two open M2 roadmap items.

### P0.1 Native-message framing in pure Krypton

- Implement Firefox native-messaging framing (4-byte little-endian length prefix + UTF-8 JSON) in pure Krypton, in `src/bridge/`.
- One-shot host: the host process starts on demand, handles one request (or one short session), and exits. No long-lived daemon in v1.
- The host reads the profile path and context from its launch arguments (passed by the launcher / extension), never from an environment variable that a web page could influence.
- Methods are allowlisted: the host rejects any method not in the registry for the active feature set, and logs the rejection (local log only, no telemetry).
- Protocol v1 message shape (exact): `{"protocol": 1, "method": "<feature>.<verb>", "requestId": "<uuid>", "payload": {...}}`. Response: `{"protocol": 1, "requestId": "<uuid>", "ok": true, "result": {...}}` or `{"ok": false, "error": {"code": "<stable-code>", "message": "<human-readable>"}}`. Error codes are stable strings (e.g. `vault.locked`, `context.forbidden`, `torrent.unavailable`), never free text the UI has to parse.

**Done when:** `test-core` includes a framing round-trip test (encode → decode → encode, byte-identical), an oversized-message rejection test, and an unknown-method rejection test.

### P0.2 Bundle the allowlisted system extension and one-shot Krypton host

- Bundle the Synapse system extension with the build (Windows ZIP/NSIS/MSIX, macOS app, Linux tarball) so it is present in a clean install with no manual step.
- The extension is allowlisted: it is the only extension that may call the Krypton host. No other extension, including user-installed WebExtensions, may open the native-messaging channel. Enforce this in the host by checking the extension ID against the allowlist, not by trusting a header.
- The host binary is installed next to the browser binary and launched only by the extension/launcher. It takes no network arguments and binds no ports.
- Add the packaging step to `tools/` so `package` output includes the host and the extension, and `doctor` verifies both are present.

**Done when:** a clean build (`apply` → `build` → `package`) produces an installable that launches, and the system extension can call one host method (`host.ping`) and get a v1 response, with no manual setup.

### P0.3 Context + identity service

- Expose the active (identity, context) pair to the extension and the host, from `src/control/` (launcher) and `src/core/` (policy).
- Provide one function the features call: `currentScope()` → `{identity, context, profilePath}`. Every feature method in this plan takes its scope from `currentScope()` and refuses to operate on a different scope.
- Add the context indicator rule (§0.4): every new feature panel shows the active context.

**Done when:** a contract test asserts that a Tor-scoped request is refused by a Shield-only method with error code `context.forbidden`, and that `currentScope()` returns the correct profile path on Windows and macOS.

### P0.4 Shared UI shell decisions

- All five features live in native Synapse chrome (M4 design tokens when they exist; until then, match the existing Synapse chrome style). Management screens are `about:` pages owned by Synapse: `about:workspaces`, `about:vault`, `about:torrents`, `about:apps`, `about:pgp`. No feature UI is a website.
- The sidebar hosts the day-to-day panels: Workspaces, Vault (locked/unlocked state + quick fill), Torrents (transfer list). PWAs live in the launcher/apps menu and the OS launcher. PGP lives as a page action plus `about:pgp`.
- No new toolbar buttons except: Vault (lock/unlock + fill), Workspaces (switcher). Torrents, PWAs, and PGP are reached from the sidebar, the apps menu, or a page action — not from new toolbar buttons.

**Owner amendment (2026-12-11):** on Linux, the five feature panels are built in
KapsuleUI (Choc window + SmackView tree) instead of Gecko chrome. The portable
model and view live in `src/core/panel_model.k` and `src/core/panel_view.k`; the
Linux host is `src/control/linux/feature_panels.ks` and builds with
`tools/synapse-linux.sh build-panels`. The Windows/macOS `about:` pages and
sidebar decisions above are unchanged. Panel data, scope gates, and refusal
messages stay in Krypton; the Linux host only draws and routes input. The panel
shell is Phase 0 work, not a feature completion: F1 still has to wire live
workspace/session data and actions into the model.

---

## F1 — Saved sessions and real workspaces

**Problem it solves:** only Vivaldi ships built-in saved sessions. Every other major browser makes the user rebuild their tab set after a restart, a crash, or a "I'll come back to this" moment. Firefox and Chrome now have tab groups and vertical tabs, so this feature is not about the tab strip — it is about persistence.

### F1.1 Concepts (exact definitions — use these words in the UI)

- **Workspace:** a named collection belonging to one profile (one identity, one context). A workspace holds: its open tabs, its pinned tabs, its bookmarks folder, and its assigned-site rules. Switching workspace switches the visible tab set. Only one workspace is active per window.
- **Session:** a named, point-in-time snapshot of a workspace's open tabs (URLs, titles, pinned state, tab order, and the active tab). A session can be restored later, into the same workspace (replace or append — user chooses at restore time) or into a new workspace.
- **Autosave:** the active workspace's current tab set is saved automatically on every change (debounced 2 seconds) to `workspaces.json` in the profile directory, so a crash or restart restores exactly where the user was. Autosave is not a named session and is never listed as one.

### F1.2 Data model

Per profile, under the profile directory:

- `synapse/workspaces.json` — schema v1:
  `{"version": 1, "activeWorkspaceId": "<uuid>", "workspaces": [{"id": "<uuid>", "name": "string, user-chosen, unique per profile", "context": "<shield|private|tor|i2p|blackout>", "identity": "<personal|work|school|creator|second>", "color": "<one of 8 fixed palette colors>", "icon": "<one of 12 fixed icons>", "pinnedTabUrls": ["..."], "bookmarkFolderId": "<id>", "assignedSites": [{"host": "example.com", "match": "exact|suffix"}], "createdAt": "<ISO-8601>", "updatedAt": "<ISO-8601>"}]}`
- `synapse/sessions/<session-id>.json` — schema v1:
  `{"version": 1, "id": "<uuid>", "workspaceId": "<uuid>", "name": "string", "createdAt": "<ISO-8601>", "tabs": [{"url": "string", "title": "string", "pinned": false, "active": false}]}`
- One file per session. Deleting a session deletes its file. No session data is stored anywhere else.
- URL rule: only `http:` and `https:` URLs are saved in sessions. `about:`, `moz-extension:`, `file:`, and `data:` URLs are skipped silently (they cannot be restored meaningfully). This is a deliberate limitation — document it in `about:workspaces`, do not work around it.

### F1.3 Behavior (exact)

1. **Create workspace:** name (required, 1–40 chars), color, icon. The new workspace starts empty with one blank tab. Its bookmarks folder is created under the profile's bookmarks at creation time and named after the workspace.
2. **Switch workspace:** sidebar list or workspace switcher. Switching saves the current workspace's autosave, then loads the target workspace's tabs. Pinned tabs are per-workspace: switching away unpins the old workspace's pinned tabs from the window and pins the new workspace's.
3. **Rename / recolor / delete workspace:** rename and recolor are free. Deleting a workspace asks once ("Delete workspace X and its N saved sessions? Its bookmarks folder is kept.") — the bookmarks folder is kept, the sessions are deleted. The last workspace in a profile cannot be deleted.
4. **Save session:** from the sidebar or `about:workspaces`, "Save current tabs as session" with a name (default: workspace name + date/time). Explicit user action only — no automatic named sessions.
5. **Restore session:** choose Replace (close current tabs in this workspace, open the session's tabs) or Append (open the session's tabs after the current ones). Restoring into a different workspace is allowed only if that workspace has the same context; otherwise the restore is refused with `context.forbidden`.
6. **Assigned sites:** a rule maps a host to a workspace. When a link to that host is opened and the user is in a different workspace of the same context, Synapse asks once per site ("Always open example.com in Workspace Work?") with Yes / No / Never ask for this site. Rules are stored per workspace. A rule never moves a tab across contexts — if the target workspace is a different context, the rule is ignored and the tab opens in the current workspace.
7. **No auto-archive, no tab hibernation in v1.** Do not add them. Tabs stay loaded; memory management is out of scope for this feature.
8. **No cloud sync in v1.** Workspaces and sessions sync only by export/import: `about:workspaces` has Export (writes one JSON file with schema v1, containing the selected workspace and its sessions) and Import (reads it back, refuses files with a different major version). No account, no server.

### F1.4 Methods (native-messaging, protocol v1)

`workspace.list`, `workspace.create`, `workspace.rename`, `workspace.delete`, `workspace.switch`, `workspace.saveSession`, `workspace.listSessions`, `workspace.restoreSession`, `workspace.deleteSession`, `workspace.export`, `workspace.import`, `workspace.setSiteRule`, `workspace.removeSiteRule`. All take scope from `currentScope()`; all refuse cross-context operation.

### F1.5 UI

- Sidebar panel "Workspaces": workspace list (color dot + icon + name + tab count), active workspace highlighted, "New workspace" button, per-workspace "Save session" action.
- `about:workspaces`: full manager — workspace list, sessions per workspace with Restore (Replace/Append) and Delete, assigned-site rules, Export/Import.
- Workspace switcher: `Ctrl+Shift+E` opens a quick switcher (this shortcut is free in Firefox; verify in `test-extension` that it does not collide with an existing binding before shipping).

### F1.6 Tests and acceptance

- Contract tests: create/switch/delete workspace; autosave round-trip (tabs in → same tabs out after a simulated restart); session save/restore Replace and Append; cross-context restore refused; assigned-site rule stored and applied; export/import round-trip; import of a wrong-version file refused.
- **Acceptance:** open 12 tabs across 2 workspaces, quit the browser, relaunch, and both workspaces restore exactly (URLs, order, pinned state, active tab). Save a named session, close all tabs, restore it with Replace, and the same 12 tabs return. Do this in a Shield profile and a Tor profile; the Tor workspace never contains a Shield tab.

---

## F3 — Krypton Vault built in (local-only password manager)

**Problem it solves:** every built-in password manager today wants a cloud account. Vault is local-only by design, and it is Brian's own code — baking it in as the native password manager is a reason to switch that no other browser can copy.

### F3.0 Crypto gate — do this before the feature ships

The current KV3 format (PBKDF2-HMAC-SHA256, 600,000 iterations, AES-256-CBC + HMAC-SHA256 encrypt-then-MAC) is documented in the `krypton-vault` README as a **private alpha: do not store real passwords until Argon2id (or scrypt) and an AEAD (XChaCha20-Poly1305 or AES-GCM) land and the format receives a security review.** That gate applies here. Before Vault ships inside Synapse:

1. Define **KV4**: Argon2id for key derivation (parameters: memory 64 MiB, iterations 3, parallelism 1 — record the exact parameters in `vault_format.k` and do not change them without a format version bump), XChaCha20-Poly1305 AEAD for the payload. Version the envelope; KV4 files carry `version: 4`.
2. Write a one-way KV3 → KV4 migration that runs on first unlock of an existing KV3 vault, keeps a backup copy of the KV3 file next to it (`vault.kv3.backup`, never deleted automatically), and verifies the migrated vault opens before discarding the in-memory KV3 data.
3. Do not ship the in-browser Vault for real passwords until KV4 is implemented and `tools/vault_verify.sh` (in the `krypton-vault` repo) passes against it. If KV4 cannot be done in this pass, the in-browser Vault ships labeled **Preview — do not store real passwords yet**, with that exact text in the UI. Do not silently ship KV3 as production.

### F3.1 Scope

- Item types in v1: **logins** (site, username, password, notes) and **secure notes**. Credit cards and identities are v2 — do not build them.
- The vault is unlocked with a master password. There is no OS-keychain integration in v1, no biometrics, no recovery key, no "forgot master password" flow. If the master password is lost, the vault is unrecoverable — say so in the setup screen, in plain words.
- The vault never syncs by default. The existing VPS sync code in the `krypton-vault` repo stays disabled. Do not wire it up in this feature. Local export/import of the encrypted vault file is allowed (the file is encrypted; exporting it is safe).
- No breach checking, no password-health scoring that needs a network service. Local-only strength meter is allowed (computed in the host, no network).

### F3.2 Architecture

- The vault lives in the Krypton host process, in memory only, while unlocked. The extension never sees a plaintext password: it sends a fill request (origin + field identifiers) and receives only the values for those fields; it sends a save request with values the user already typed.
- Vault file location: one vault file per identity, at `<profile-root>/../vault/<identity>.kv4` — i.e. per identity, not per context, so it is shared across that identity's contexts and survives profile deletion of a single context. Deleting an identity asks about its vault separately.
- Unlock: master password entry happens in a Synapse-owned dialog (native chrome), never in a web page and never in page DOM.
- The host holds the derived key in memory only. It never writes the key or any plaintext to disk, to a log, or to the extension.

### F3.3 Behavior (exact)

1. **First run:** if no vault exists for the identity, the Vault button offers "Create vault". Setup asks for a master password (minimum 12 characters, shown with a strength meter) and a confirmation. The vault file is created empty.
2. **Fill:** on a login form, if the vault is unlocked and has an entry whose site matches the page origin (exact host match, plus subdomain match only when the user enabled "match subdomains" for that entry), the Vault button offers the matching username(s). The user picks one; the host returns the credentials and the extension fills the fields. If the vault is locked, the button offers "Unlock Vault" instead.
3. **Save:** after the user submits a login form with credentials not in the vault, Synapse offers "Save to Vault?" with Save / Never for this site / Dismiss. Saving stores the origin, username, and password. Updating an existing entry asks "Update the saved password for this site?" — never overwrites silently.
4. **Generate:** the password generator (in the Vault panel and in the save prompt) produces 20-character passwords by default, letters + digits + symbols, with length adjustable 12–64 and a symbols on/off toggle. Generation happens in the host.
5. **Management:** `about:vault` lists entries (searchable), lets the user view (requires the vault to be unlocked; viewing a password requires a re-type of the master password), edit, delete, and add secure notes. It also has Import (from Firefox `logins.json` and from CSV with columns `url,username,password`) and Export (encrypted vault file only — there is no plaintext export, ever).
6. **Autofill scope:** fill and save work in all contexts, because the vault is local-only and no network is involved. The vault never sends credentials to a page whose origin does not match the stored site.

### F3.4 Methods (native-messaging, protocol v1)

`vault.status` (locked/unlocked, whether a vault exists), `vault.create`, `vault.unlock`, `vault.lock`, `vault.listEntries` (metadata only — site, username, never passwords), `vault.getCredentials` (fill; returns credentials for one entry id + origin), `vault.saveEntry`, `vault.updateEntry`, `vault.deleteEntry`, `vault.generatePassword`, `vault.importFirefox`, `vault.importCsv`, `vault.exportEncrypted`, `vault.changeMasterPassword` (re-encrypts the vault with a new key; requires the old password).

### F3.5 Lock rules (exact — do not soften)

The vault locks automatically on **any** of these: 15 minutes without a fill/save/generate call (idle timer in the host); the browser quits; the user clicks Lock; the user switches identity; the screen locks (where the OS reports it). There is no "keep unlocked forever" setting in v1. The idle timeout is adjustable in `about:vault` between 5 and 60 minutes; the default is 15.

### F3.6 Tests and acceptance

- Contract tests: create/unlock/lock; wrong master password refused (and the failure counter: 5 wrong attempts in a row locks the vault for 60 seconds — rate limiting is in the host, not the UI); fill returns the right credentials for the right origin and refuses a mismatched origin; save/update/delete round-trip; generate produces the requested length/charset; import from Firefox `logins.json` round-trips; KV3 → KV4 migration preserves every entry byte-for-byte (test with a fixture vault).
- **Acceptance:** create a vault, save 3 logins, lock it, quit, relaunch, unlock, and all 3 fill correctly on their sites. Enter the wrong master password 5 times and the 60-second lockout engages. Export the encrypted vault file, delete the vault, import the file back with the master password, and all entries return.

---

## F8 — PGP in the browser (decrypt + verify)

**Problem it solves:** nobody can decrypt a PGP message inside webmail without copying it to another app. Synapse can, because Brian already has the PGP code (iObserver) and the key storage (Vault). This feature depends on F3 — build F3 first.

### F8.0 Dependency

F8 requires F3 (Vault, KV4) to be complete and passing its acceptance tests. Private keys are stored in the Vault envelope. Do not build a separate key store. If F3 is not done, F8 does not start.

### F8.1 Scope (v1 — decrypt and verify only)

- **Decrypt** PGP messages (armored, inline or PGP/MIME) and **verify** signatures. That is the whole v1.
- **Encrypting and signing outgoing mail is v2.** Do not build compose-time encryption in this pass. The UI must not offer it.
- Works on any page: the user selects armored text (or Synapse detects it on the page) and asks Synapse to decrypt it. Webmail (Gmail, Proton, any webmail) is the primary case, not a special case — there is no per-provider code in v1.
- Keys: the user imports an existing private key (armored, from a file or pasted text) or generates a new one. Generation: Ed25519 primary key + Cv25519 encryption subkey (the modern GopenPGP default). Do not offer RSA key generation in v1.

### F8.2 Architecture

- Decryption happens in the Krypton host process using GopenPGP v3.3.0 (same pin as iObserver — see §0.2 and spike S2). The extension never sees a private key and never sees plaintext except to display it in a Synapse-owned panel.
- Private keys are stored in the Vault (KV4 envelope) as Vault items of a new type, `pgp-key`. The passphrase that protects a key is the key's own passphrase, entered in a Synapse-owned dialog — it is not the vault master password, and it is never stored.
- **Plaintext is never written back into the page.** The decrypted text is shown in a Synapse-owned panel (sidebar or modal owned by Synapse chrome). Page scripts cannot read it. This is a security rule, not a UI preference: do not "helpfully" paste the result into the page.
- The host keeps the unlocked private key in memory only, for the shortest time needed: it is dropped from memory when the vault locks, when the identity switches, or after 5 minutes without a decrypt call, whichever comes first.

### F8.3 Behavior (exact)

1. **Detect:** when a page contains a PGP armored block (`-----BEGIN PGP MESSAGE-----`), the page-action button appears. Clicking it lists the armored blocks found on the page (first 80 characters each as a preview) for the user to pick one. The user can also select text manually and right-click → "Decrypt with Synapse".
2. **Unlock:** if the vault is locked, decrypting first asks for the vault master password (Synapse dialog). If the private key has its own passphrase, that is asked next (separate Synapse dialog, with the key's fingerprint shown so the user knows which key is being unlocked).
3. **Result:** the panel shows the decrypted plaintext, the sender's key fingerprint if the message was signed, and a verification line: "Signature valid — signed by <fingerprint>" or "No signature" or "Signature INVALID — do not trust this message" (in red, with the plaintext still shown but the warning unmissable). A failed decryption (wrong key, wrong passphrase, corrupted message) shows "Could not decrypt this message" and the reason in plain words — never a stack trace.
4. **Key management (`about:pgp`):** list keys (fingerprint, user ID, created date, type), import a private key, generate a new keypair, export a public key (armored, to clipboard or file), delete a key (asks for the vault master password, then deletes). Public keys of contacts are **not** managed in v1 — decryption of messages to the user needs only the user's private key.
5. **iObserver note:** the iObserver camera/OCR hyphen misread issue does not apply here — the browser reads page text, not a camera. Do not import iObserver's OCR code. The shared piece with iObserver is the GopenPGP version pin and the key format, nothing else.

### F8.4 Methods (native-messaging, protocol v1)

`pgp.listKeys`, `pgp.importKey`, `pgp.generateKeypair`, `pgp.exportPublicKey`, `pgp.deleteKey`, `pgp.decrypt` (takes armored text + key id, returns plaintext + signature status), `pgp.detectBlocks` (takes page text, returns the armored blocks found — used by the page action).

### F8.5 Tests and acceptance

- Contract tests with known-answer vectors: decrypt a message encrypted to a test key and compare byte-for-byte; verify a valid signature; reject a tampered message (signature invalid); wrong passphrase refused; decrypt with the wrong key refused; armored-block detection finds 0, 1, and 3 blocks correctly.
- **Acceptance:** import a test private key into the Vault, open a page containing an armored message encrypted to that key, decrypt it from the page action, and the plaintext appears in the Synapse panel (and nowhere in the page DOM — assert this in the test by checking the page has no plaintext node). Verify a signed message shows the correct fingerprint. Lock the vault and confirm decrypt now asks for the master password again.

---

## F4 — Native torrents via Orbit

**Problem it solves:** magnet links that just work, streaming in the browser, no separate app. No major browser ships this. Brian already built the client — this feature wires it into the browser.

### F4.0 Dependency

F4 needs spike S3 answered (can the Krypton host speak the Orbit `orbit-engine` bridge protocol without engine changes?). If S3 says engine changes are needed, those changes go in the `orbit` repo first, then this feature proceeds. Do not fork the engine into Synapse.

### F4.1 Architecture

- The Orbit engine (`native/src/bin/orbit-engine.rs`) runs as a **child process of the Krypton host**, supervised by it: the host starts it when the first torrent action happens, and stops it when the browser quits or the last transfer finishes and the user has not asked it to keep seeding. The engine is not a daemon and is not started at login.
- The host speaks the engine's existing bridge protocol. No new engine protocol in v1. The extension talks to the host via the v1 native-messaging protocol (`torrent.*` methods); it never talks to the engine directly.
- Download directory: per profile, `<profile>/downloads/torrents/` by default; the user can change it per transfer or in `about:torrents`. Fast-resume and settings data use Orbit's existing device-local JSON persistence, scoped per profile.
- Seeding state and transfer list are per profile. Switching to a profile with no torrents shows an empty list — torrent state never leaks across profiles.

### F4.2 Behavior (exact)

1. **Adding:** magnet links, `.torrent` files (downloaded or opened), and dragged `.torrent` files are intercepted by the system extension and open the "Add torrent" panel — never auto-start. The panel shows the metadata preview (name, size, file list with checkboxes), destination, and start-paused option, exactly as Orbit's existing preview does. The user confirms; only then does the transfer start.
2. **Transfers:** pause, resume, pause-all, resume-all, remove (keep data / delete data — the user chooses every time; there is no silent default delete). Per-transfer and global upload/download limits. File-level selection and progress, ratio, ETA, peer health, info hash, copy-magnet, open-folder — reuse Orbit's existing transfer-detail model; do not redesign it.
3. **Completion policy (default): stop when complete.** The user can change a transfer to "keep seeding" or set a ratio/elapsed-time seeding stop target. The default is stop-when-complete because a browser that silently seeds is a surprise. Say so in the UI.
4. **Network defaults (match Orbit's conservative defaults):** fresh installs are Offline until the user picks a network mode; default mode for browser-added transfers is Standard with the stop-when-complete policy; DHT on; PEX as the engine manages it; incoming peer connections off; UPnP off. Do not change these defaults for the browser.
5. **Context rule (§0.3): torrents run in Shield only in v1.** In Private, Tor, I2P, and Blackout, the Torrents panel shows: "Torrents are disabled in this context. Switch to a Shield workspace to use torrents." There is no setting to override this in v1. Rationale, recorded here so nobody re-litigates it: torrent traffic would bypass the context's routing and leak the user's IP to peers and trackers. A Tor user running a torrent in the clear is worse than no torrent at all.
6. **Streaming:** where the engine supports sequential download, the transfer panel offers "Play while downloading" for media files, opening the file in the OS default player once enough data is buffered. If the engine does not support it for a given transfer, the button is hidden — never shown disabled with no explanation.
7. **Safety:** a torrent is never started from a page without the user's confirmation in the Add panel. A `.torrent` file downloaded in a Tor/I2P/Blackout context is saved as a file only; it is not offered to the engine.

### F4.3 Methods (native-messaging, protocol v1)

`torrent.add` (magnet or .torrent bytes + options), `torrent.preview` (metadata before adding), `torrent.list`, `torrent.pause`, `torrent.resume`, `torrent.pauseAll`, `torrent.resumeAll`, `torrent.remove` (with `deleteData: true|false`), `torrent.setLimits`, `torrent.setCompletionPolicy`, `torrent.engineStatus` (running/stopped, mode). All refused with `context.forbidden` outside Shield.

### F4.4 Tests and acceptance

- Reuse Orbit's `native/tests/bridge.rs` (localhost tracker + peer) for engine-level behavior. Add Synapse contract tests: add → preview → start → pause → resume → remove (keep data, then delete data); context refusal in Tor; Add panel never auto-starts; stop-when-complete is the default.
- **Acceptance:** in a Shield profile, add a legal test torrent (use the metadata-smoke path: `cargo run --bin metadata-smoke -- <file>.torrent` as the fixture), confirm the preview, start it against the localhost test peer, pause/resume it, let it complete, and confirm seeding stopped automatically. Switch to a Tor profile and confirm the Torrents panel refuses with the context message and no engine process starts.

---

## F5 — PWAs, properly (install a site as an app)

**Problem it solves:** Firefox removed PWA support and users still vote to bring it back. Nobody ships a good version. Synapse can, because it already launches isolated profiles.

### F5.1 Design decision (the whole feature rests on this)

Firefox's PWA support is gone, and building a new app runtime inside Gecko is out of scope. So an installed app is **a dedicated Synapse profile launched in a chromeless app-mode window**:

- One profile per installed app: Shield context, identity named after the app (e.g. `app:example-notes`).
- The app window has no tab bar, no address bar, no toolbar — just the site, with a minimal Synapse app menu (app name, "Open in Synapse", "Uninstall app", "About this app").
- The app gets its own icon (from the manifest, or the site's favicon), its own desktop entry / Start menu / launcher entry, and its own storage — isolated from the main browser and from every other app.
- This is an honest implementation of "install a site as an app" on the Firefox base. Do not claim it is something else in the UI or docs.

Spike S1 (exact Gecko app-mode mechanism) must report before implementation starts. If S1 finds app-mode windows are not achievable, the fallback is: app opens in a normal Synapse window with chrome hidden by the overlay, still in its own profile. The fallback still ships as v1; the profile isolation is the feature, the chromeless window is polish.

### F5.2 Behavior (exact)

1. **Install:** when a page has a web app manifest (name, start_url, icons), the address bar shows "Install" (plus icon). Clicking it shows the install sheet: app name (from manifest, editable), icon preview, start URL, and "Install". Any site without a manifest can still be installed via the menu: "Install this site as an app" — name defaults to the page title, icon defaults to the favicon.
2. **Manifest fields used:** `name` (fallback `short_name`, fallback page title), `start_url` (fallback current URL), `icons` (largest PNG; fallback favicon), `theme_color` (window chrome tint), `scope` (fallback the start URL's directory). `display` is ignored — the app always opens chromeless.
3. **Scope enforcement:** inside the app window, navigation within the manifest scope stays in the app. A link outside the scope opens in the main Synapse browser (Shield, current identity), never inside the app window. This prevents an "app" from silently becoming a general browser.
4. **Running:** apps are listed in the Synapse apps menu and in the OS launcher (desktop entry / Start menu shortcut / `.desktop` file, per platform). Launching an app opens its profile in app mode. The app's storage (cookies, local storage, service workers, cache) lives in its own profile and nowhere else.
5. **Service workers:** they work, because the app is a real Gecko profile. Push notifications are **not** supported in v1 — do not add them. Badging is not supported in v1.
6. **Uninstall:** from the app menu or `about:apps`, "Uninstall" removes the desktop entry and deletes the app's profile (after one confirmation: "Uninstall X? Its saved data, logins, and settings for this app will be deleted."). Uninstalling never touches the main browser profile.
7. **Updates:** the app re-reads the manifest on launch and updates its name/icon if they changed. There is no background update check.

### F5.3 Data model

Per identity, under the profile root: `synapse/apps.json` — schema v1:
`{"version": 1, "apps": [{"id": "<uuid>", "name": "string", "startUrl": "string", "scope": "string", "iconPath": "string (local file under the app profile)", "themeColor": "string|null", "profileName": "string (synapse-app-<slug>)", "installedAt": "<ISO-8601>", "manifestUrl": "string|null"}]}`

### F5.4 Methods (native-messaging, protocol v1)

`app.list`, `app.install` (manifest or manual), `app.launch`, `app.uninstall`, `app.updateFromManifest`. The launcher (`src/control/`) owns profile creation and the desktop entry; the extension owns detection and the install sheet.

### F5.5 Tests and acceptance

- Contract tests: install from a manifest fixture (name/icon/scope parsed correctly); install without a manifest (title + favicon fallback); out-of-scope link opens in the main browser, not the app; uninstall deletes the app profile and the desktop entry; launching an app uses its own profile (assert the profile path).
- **Acceptance:** install a test manifest app, launch it from the OS launcher, confirm it opens chromeless in its own window with its own icon, confirm a cookie set in the app does not appear in the main browser, click an out-of-scope link and confirm it opens in the main browser, uninstall it and confirm its profile directory is gone.

---

## Release gates (apply to the whole plan)

1. `test-core` and `test-extension` pass on Windows and macOS for every feature before it merges. Linux build check for F4 (Orbit engine) and F5 (desktop entry) specifically.
2. No feature merges with a known cross-context leak. The leak test list from the M3 roadmap (proxy-loss, DNS, WebRTC, localhost/LAN, extension) is run for F1, F3, F4, F8 at minimum.
3. Docs updated with each feature: `docs/ROADMAP.md` (check the item off), `docs/PRIVACY.md` (any new data stored, where, and for how long), and this plan (mark the feature done with its date).
4. No security or certification claims. Synapse makes no security certification claim for any of this work (same rule as the README's Blackout note).
5. Version the native protocol: if a feature needs a breaking protocol change, bump to v2 and record it in `src/bridge/` — do not silently extend v1.

---

## The five features — all together (delivery checklist)

This is the complete list. A feature is done only when its acceptance test in its section passes and the release gates above are met.

| # | Feature | Depends on | Done when (acceptance, in one line) | Status |
|---|---|---|---|---|
| F1 | Saved sessions and real workspaces | Phase 0 | 12 tabs across 2 workspaces restore exactly after quit/relaunch; a named session restores with Replace; no cross-context tabs | Not started |
| F3 | Krypton Vault built in (local-only password manager) | Phase 0, KV4 crypto gate (§3.0) | 3 logins save/fill correctly after relaunch; 5 wrong passwords trigger the 60-second lockout; encrypted export/import round-trips | Not started |
| F8 | PGP in the browser (decrypt + verify) | F3 (Vault stores the keys) | An armored message decrypts into the Synapse panel (never into page DOM); a signed message shows the right fingerprint; locking the vault re-asks for the master password | Not started |
| F4 | Native torrents via Orbit | Phase 0, spike S3 | A test torrent previews, downloads, pauses/resumes, completes, and stops seeding automatically; Tor profile refuses with the context message and starts no engine | Not started |
| F5 | PWAs, properly (install a site as an app) | Phase 0, spike S1 | A test app installs, launches chromeless in its own profile with its own icon, keeps its cookies out of the main browser, and uninstalls cleanly | Not started |

**Build order reminder:** Phase 0 → F1 → F3 → F8 → F4 → F5.
