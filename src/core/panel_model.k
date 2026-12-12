// Copyright 2026 The Synapse Authors.
// Licensed under the GPL-3.0 license (see LICENSE).
//
// panel_model.k - portable model for the five Synapse feature panels.
//
// The Linux app (src/control/linux/feature_panels.ks) draws this model with
// SmackUI. Windows and macOS may use the same registry and rules behind their
// own chrome. Nothing here touches the network, the filesystem, or a window:
// the host passes the active scope and the current workspaces.json text in,
// and gets plain strings back.
//
// A scope always comes from scope.k. Panels never guess a context and never
// fall back to Shield. Torrents are the one v1 panel that is refused outside
// Shield (§4.4); the panel still opens so it can explain the refusal.

import "k:json_parse"
import "scope.k"

// === registry ===

func panelIds() { emit "workspaces,vault,torrents,apps,pgp" }
func panelCount() { emit 5 }

func panelIdAt(index) {
    let i = toInt(index)
    if i == 0 { emit "workspaces" }
    if i == 1 { emit "vault" }
    if i == 2 { emit "torrents" }
    if i == 3 { emit "apps" }
    if i == 4 { emit "pgp" }
    emit ""
}

func panelIndex(panel) {
    let i = 0
    while i < panelCount() {
        if panelIdAt(i) == panel { emit i }
        i += 1
    }
    emit -1
}

func panelValid(panel) {
    if panelIndex(panel) < 0 { emit 0 }
    emit 1
}

func panelLabel(panel) {
    if panel == "workspaces" { emit "Workspaces" }
    if panel == "vault" { emit "Vault" }
    if panel == "torrents" { emit "Torrents" }
    if panel == "apps" { emit "Apps" }
    if panel == "pgp" { emit "PGP" }
    emit ""
}

func panelSubtitle(panel) {
    if panel == "workspaces" { emit "Saved sessions and per-profile workspaces" }
    if panel == "vault" { emit "Local-only password manager" }
    if panel == "torrents" { emit "Native transfers via Orbit" }
    if panel == "apps" { emit "Installed sites run in their own profiles" }
    if panel == "pgp" { emit "Decrypt and verify on any page" }
    emit ""
}

func panelNext(active, delta) {
    let idx = panelIndex(active)
    if idx < 0 { idx = 0 }
    let n = panelCount()
    let next = (idx + toInt(delta)) % n
    if next < 0 { next = next + n }
    emit panelIdAt(next)
}

// === scope display and gates ===

// The §0.4 context indicator. Every panel renders this from the active scope;
// it is never hardcoded to Shield.
func panelContextBadge(scope) {
    let context = scopeContextLabel(scopeField(scope, "context"))
    let identity = scopeIdentityLabel(scopeField(scope, "identity"))
    if context == "" { emit "No context" }
    if identity == "" { emit context }
    emit context + " / " + identity
}

func panelScopePath(scope) {
    emit scopeField(scope, "profilePath")
}

// "" means the panel may work in this scope. Otherwise this is the exact
// one-line explanation the panel shows. Torrents are Shield-only in v1.
func panelGateMessage(panel, scope) {
    if scopeValid(scope) != 1 { emit "The active scope is unavailable." }
    if panel == "torrents" && scopeField(scope, "context") != "shield" {
        emit "Torrents are disabled in this context. Switch to a Shield workspace to use torrents."
    }
    emit ""
}

// Disabled nav items are still selectable so the panel can explain the
// refusal; this only controls styling and quick-switch behavior.
func panelNavEnabled(panel, scope) {
    if panelValid(panel) != 1 { emit 0 }
    if panelGateMessage(panel, scope) != "" { emit 0 }
    emit 1
}

func panelEmptyMessage(panel, scope, rows) {
    let gate = panelGateMessage(panel, scope)
    if gate != "" { emit gate }
    if panel == "workspaces" {
        if rows != "" { emit "" }
        emit "No workspaces yet."
    }
    if panel == "vault" { emit "Vault is locked." }
    if panel == "torrents" { emit "No transfers." }
    if panel == "apps" { emit "No installed apps." }
    if panel == "pgp" { emit "No PGP keys yet." }
    emit ""
}

func panelEmptyDetail(panel, scope) {
    if panelGateMessage(panel, scope) != "" {
        emit "Methods in this family are refused with context.forbidden."
    }
    if panel == "workspaces" {
        emit "Create a workspace to keep tabs, pinned sites, and sessions per profile."
    }
    if panel == "vault" {
        emit "One vault per identity. Unlock and entry management arrive with F3."
    }
    if panel == "torrents" {
        emit "Shield only. Default completion policy: stop when complete."
    }
    if panel == "apps" {
        emit "Each app gets its own Shield profile and its own storage."
    }
    if panel == "pgp" {
        emit "Private keys live in the identity Vault. Plaintext stays in Synapse panels."
    }
    emit ""
}

// === stable view tags / actions ===

func panelTagNavBase() { emit 100 }
func panelTagRowBase() { emit 200 }
func panelTagNewWorkspace() { emit 300 }
func panelTagSaveSession() { emit 301 }
func panelTagLockVault() { emit 302 }

func panelActionForTag(tag) {
    let t = toInt(tag)
    if t >= panelTagNavBase() && t < panelTagNavBase() + panelCount() {
        emit "panel." + panelIdAt(t - panelTagNavBase())
    }
    if t >= panelTagRowBase() && t < panelTagRowBase() + 32 {
        emit "row." + (t - panelTagRowBase())
    }
    if t == panelTagNewWorkspace() { emit "workspace.new" }
    if t == panelTagSaveSession() { emit "workspace.saveSession" }
    if t == panelTagLockVault() { emit "vault.lock" }
    emit ""
}

// Selection is the workspace row index inside the active panel. -1 means no
// row is selected.
func panelSelectRow(activePanel, rows, current, step) {
    let n = workspaceRowCount(rows)
    if activePanel != "workspaces" || n < 1 { emit -1 }
    let next = toInt(current) + toInt(step)
    if next < 0 { next = 0 }
    if next >= n { next = n - 1 }
    emit next
}

// === workspaces.json (F1 schema v1) ===

// One tab-separated row per workspace:
//   id, name, color, icon, active, tabCount
// Names are sanitized so one workspace cannot inject extra rows or fields.
// Returns "" for missing, malformed, or empty documents.
func workspaceRows(doc) {
    if doc == "" { emit "" }
    let m = jpParse(doc)
    let n = jpArrLen(m, "workspaces")
    if n < 1 { emit "" }
    let activeId = jpGet(m, "activeWorkspaceId")
    let rows = ""
    let i = 0
    while i < n {
        let id = jpGet(m, "workspaces." + i + ".id")
        if id != "" {
            let name = jpGet(m, "workspaces." + i + ".name")
            if name == "" { name = "Workspace " + (i + 1) }
            name = panelSafeText(name)
            let color = jpGet(m, "workspaces." + i + ".color")
            if color == "" { color = "slate" }
            let icon = jpGet(m, "workspaces." + i + ".icon")
            if icon == "" { icon = "folder" }
            let tabCount = toInt(jpGet(m, "workspaces." + i + ".tabCount"))
            if tabCount < 0 { tabCount = 0 }
            if tabCount == 0 { tabCount = jpArrLen(m, "workspaces." + i + ".tabs") }
            let active = 0
            if activeId != "" && id == activeId { active = 1 }
            if activeId == "" && i == 0 { active = 1 }
            let row = id + "\t" + name + "\t" + color + "\t" + icon + "\t" + active + "\t" + tabCount
            if rows == "" { rows = row } else { rows = rows + "\n" + row }
        }
        i += 1
    }
    emit rows
}

func workspaceRowCount(rows) {
    if rows == "" { emit 0 }
    emit lineCount(rows)
}

func workspaceRowAt(rows, index) {
    let i = toInt(index)
    if i < 0 || i >= workspaceRowCount(rows) { emit "" }
    emit getLine(rows, i)
}

func workspaceRowId(row)     { emit panelField(row, 0) }
func workspaceRowName(row)   { emit panelField(row, 1) }
func workspaceRowColor(row)  { emit panelField(row, 2) }
func workspaceRowIcon(row)   { emit panelField(row, 3) }
func workspaceRowActive(row) { emit toInt(panelField(row, 4)) }
func workspaceRowTabs(row)   { emit toInt(panelField(row, 5)) }

func workspaceRowsActiveId(rows) {
    let i = 0
    while i < workspaceRowCount(rows) {
        let row = workspaceRowAt(rows, i)
        if workspaceRowActive(row) == 1 { emit workspaceRowId(row) }
        i += 1
    }
    emit ""
}

// F1 URL rule: only http and https URLs are saved. Everything else is skipped
// silently by the session writer.
func workspaceUrlSavable(url) {
    if startsWith(url, "https://") && len(url) > 8 { emit 1 }
    if startsWith(url, "http://") && len(url) > 7 { emit 1 }
    emit 0
}

func workspaceColorValid(color) {
    emit contains(",slate,blue,green,amber,violet,rose,teal,orange,", "," + color + ",")
}

func workspaceIconValid(icon) {
    emit contains(
        ",folder,book,briefcase,code,flask,globe,heart,music,shield,star,tools,work,",
        "," + icon + ","
    )
}

// === string helpers shared by the view and the Linux adapter ===

// Nth tab-separated field. Returns "" when out of range. Text records use
// tabs only as field separators; all user-provided text is sanitized first.
func panelField(value, index) {
    let want = toInt(index)
    if want < 0 { emit "" }
    let n = len(value)
    let i = 0
    let cur = 0
    let start = 0
    while i <= n {
        if i == n || value[i] == "\t" {
            if cur == want { emit substring(value, start, i) }
            cur += 1
            start = i + 1
            if cur > want { emit "" }
        }
        i += 1
    }
    emit ""
}

func panelSafeText(value) {
    let out = replace(value, "\t", " ")
    out = replace(out, "\n", " ")
    out = replace(out, "\r", " ")
    emit out
}
