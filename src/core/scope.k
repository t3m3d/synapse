// Copyright 2026 The Synapse Authors.
// Licensed under the GPL-3.0 license (see LICENSE).
//
// scope.k — the single (identity, context, profile) scope every feature uses.
//
// A scope is the (identity, context) pair plus the profile directory that
// belongs to it (FEATURES-PLAN.md §0.3). The launcher constructs the scope when
// it starts a profile; the host receives the profile path and the pair from its
// launch arguments and calls scopeFromPath(). Feature code never guesses a
// profile location and never falls back to a shared one.
//
// The scope value is a json_parse map (`jpGet`-compatible) with exactly three
// leaves: identity, context, profilePath. Contexts and identities are stored as
// the stable ids below; labels exist only for display. An invalid platform,
// context, identity, or path yields "" — callers must fail closed.
//
// Context indicator rule (§0.4): every feature panel renders
// scopeContextLabel(scopeField(scope, "context")) from this scope, using the
// same indicator as the browser chrome. A panel never assumes Shield.

import "k:json_parse"

// === canonical ids and labels ===

func scopeContext(value) {
    if value == "shield" || value == "Shield" { emit "shield" }
    if value == "private" || value == "Private" { emit "private" }
    if value == "tor" || value == "Tor" { emit "tor" }
    if value == "i2p" || value == "I2P" { emit "i2p" }
    if value == "blackout" || value == "Blackout" { emit "blackout" }
    emit ""
}

func scopeContextLabel(context) {
    if context == "shield" { emit "Shield" }
    if context == "private" { emit "Private" }
    if context == "tor" { emit "Tor" }
    if context == "i2p" { emit "I2P" }
    if context == "blackout" { emit "Blackout" }
    emit ""
}

func scopeIdentity(value) {
    if value == "personal" || value == "Personal" { emit "personal" }
    if value == "work" || value == "Work" { emit "work" }
    if value == "school" || value == "School" { emit "school" }
    if value == "creator" || value == "Creator" { emit "creator" }
    if value == "second" || value == "Second" ||
       value == "second-account" || value == "Second account" { emit "second" }
    // F5 installed apps are their own identity (plan §5.3): app:<slug>.
    if startsWith(value, "app:") && scopeAppSlug(value) != "" { emit value }
    emit ""
}

func scopeIdentityLabel(identity) {
    if identity == "personal" { emit "Personal" }
    if identity == "work" { emit "Work" }
    if identity == "school" { emit "School" }
    if identity == "creator" { emit "Creator" }
    if identity == "second" { emit "Second account" }
    if startsWith(identity, "app:") && scopeAppSlug(identity) != "" {
        emit substring(identity, 4, len(identity))
    }
    emit ""
}

// Lowercase slug after "app:"; 1-64 chars from [a-z0-9-].
func scopeAppSlug(identity) {
    if !startsWith(identity, "app:") { emit "" }
    let slug = substring(identity, 4, len(identity))
    if len(slug) < 1 || len(slug) > 64 { emit "" }
    let allowed = "abcdefghijklmnopqrstuvwxyz0123456789-"
    let i = 0
    while i < len(slug) {
        if !contains(allowed, substring(slug, i, i + 1)) { emit "" }
        i += 1
    }
    emit slug
}

func scopeIdentityFolder(identity) {
    if identity == "personal" { emit "personal" }
    if identity == "work" { emit "work" }
    if identity == "school" { emit "school" }
    if identity == "creator" { emit "creator" }
    if identity == "second" { emit "second-account" }
    if startsWith(identity, "app:") && scopeAppSlug(identity) != "" {
        emit replace(identity, ":", "-")
    }
    emit ""
}

// === paths ===

// Only the platforms this plan names, plus Linux for the SmackUI panels. An
// unknown platform is a hard refusal, not a guessed separator.
func scopePlatform(platform) {
    if platform == "windows" || platform == "macos" || platform == "linux" { emit platform }
    emit ""
}

func scopeSeparator(platform) {
    if scopePlatform(platform) == "windows" { emit "\\" }
    emit "/"
}

func scopeTrimTrailing(path, platform) {
    let sep = scopeSeparator(platform)
    let out = path
    let floor = 1
    if scopePlatform(platform) == "windows" { floor = 3 }  // keep "C:\"
    while len(out) > floor && substring(out, len(out) - 1, len(out)) == sep {
        out = substring(out, 0, len(out) - 1)
    }
    emit out
}

func scopeIsAbsolute(platform, path) {
    let p = scopePlatform(platform)
    if p == "" || len(path) == 0 { emit 0 }
    if p == "windows" {
        if startsWith(path, "\\\\") { emit 1 }
        if len(path) >= 3 && path[1] == ":" &&
           (path[2] == "\\" || path[2] == "/") { emit 1 }
        emit 0
    }
    if path[0] == "/" { emit 1 }
    emit 0
}

// Directory name for one (context, identity). Shield and I2P keep the launcher's
// historical names; the other contexts add their id so two modes never share a
// durable directory. Ephemeral contexts are still wiped by the launcher — this
// function only names the scope.
func scopeProfileFolder(context, identity) {
    let ctx = scopeContext(context)
    let id = scopeIdentity(identity)
    if ctx == "" || id == "" { emit "" }
    let folder = scopeIdentityFolder(id)
    if ctx == "shield" { emit "synapse-" + folder }
    if ctx == "i2p" { emit "synapse-i2p-" + folder }
    emit "synapse-" + ctx + "-" + folder
}

func scopeProfilePath(platform, root, context, identity) {
    let p = scopePlatform(platform)
    if p == "" || scopeIsAbsolute(p, root) != 1 { emit "" }
    let folder = scopeProfileFolder(context, identity)
    if folder == "" { emit "" }
    let base = scopeTrimTrailing(root, p)
    let sep = scopeSeparator(p)
    // Keep "C:\" a single separator when the root is a drive root.
    if substring(base, len(base) - 1, len(base)) == sep { emit base + folder }
    emit base + sep + folder
}

// === scope values ===

func scopeValue(identity, context, profilePath) {
    let id = scopeIdentity(identity)
    let ctx = scopeContext(context)
    if id == "" || ctx == "" || len(profilePath) == 0 { emit "" }
    let m = jmNew()
    m = jmSet(m, "identity", id)
    m = jmSet(m, "context", ctx)
    m = jmSet(m, "profilePath", profilePath)
    emit m
}

func scopeField(scope, key) {
    emit jpGet(scope, key)
}

// Launcher constructor: the profile root for the platform plus the chosen
// (identity, context). Returns "" when any input is unknown.
func currentScope(platform, root, identity, context) {
    let path = scopeProfilePath(platform, root, context, identity)
    if path == "" { emit "" }
    emit scopeValue(identity, context, path)
}

// Host constructor: the launcher computed the path, so it is authoritative, but
// it must still be absolute for the named platform.
func scopeFromPath(platform, profilePath, identity, context) {
    if scopeIsAbsolute(platform, profilePath) != 1 { emit "" }
    emit scopeValue(identity, context, profilePath)
}

func scopeValid(scope) {
    let id = scopeField(scope, "identity")
    let ctx = scopeField(scope, "context")
    if id == "" || scopeIdentity(id) != id { emit 0 }
    if ctx == "" || scopeContext(ctx) != ctx { emit 0 }
    if len(scopeField(scope, "profilePath")) == 0 { emit 0 }
    emit 1
}

func scopeSameContext(a, b) {
    let ca = scopeField(a, "context")
    if ca == "" || ca != scopeField(b, "context") { emit 0 }
    emit 1
}

func scopeEscape(value) {
    let escaped = replace(value, "\\", "\\\\")
    escaped = replace(escaped, "\"", "\\\"")
    escaped = replace(escaped, "\r", "\\r")
    escaped = replace(escaped, "\n", "\\n")
    emit escaped
}

// Protocol-ready scope object. Empty for an invalid scope so a host can refuse
// instead of handing the UI a half-scope.
func scopeJson(scope) {
    if scopeValid(scope) != 1 { emit "" }
    emit "{\"identity\":\"" + scopeEscape(scopeField(scope, "identity")) +
         "\",\"context\":\"" + scopeEscape(scopeField(scope, "context")) +
         "\",\"profilePath\":\"" + scopeEscape(scopeField(scope, "profilePath")) +
         "\"}"
}

// === cross-context refusal ===

// allowedContexts is "*" or a comma-separated list of context ids. Whole-token
// matching: "tor" never widens to "torrent".
func scopeRequire(scope, allowedContexts) {
    if scopeValid(scope) != 1 { emit "context.forbidden" }
    if allowedContexts == "*" { emit "ok" }
    if contains("," + allowedContexts + ",", "," + scopeField(scope, "context") + ",") {
        emit "ok"
    }
    emit "context.forbidden"
}

// The Phase 0 method policy. Torrents and app installs are Shield-only in v1
// (plan §0.3, §4.4); workspaces, Vault, and PGP act on the host's own scope and
// check target data separately. Unknown families are refused.
func scopeMethodContexts(method) {
    if method == "host.ping" || method == "host.scope" { emit "*" }
    if startsWith(method, "torrent.") { emit "shield" }
    if startsWith(method, "app.") { emit "shield" }
    if startsWith(method, "workspace.") { emit "*" }
    if startsWith(method, "vault.") { emit "*" }
    if startsWith(method, "pgp.") { emit "*" }
    emit ""
}

func scopeCheckMethod(scope, method) {
    if scopeValid(scope) != 1 { emit "context.forbidden" }
    let allowed = scopeMethodContexts(method)
    if allowed == "" { emit "protocol.unknown_method" }
    emit scopeRequire(scope, allowed)
}

func scopeForbiddenMessage(scope) {
    let label = scopeContextLabel(scopeField(scope, "context"))
    if label == "" { emit "The active scope is unavailable" }
    emit "This feature is not available in the " + label + " context"
}
