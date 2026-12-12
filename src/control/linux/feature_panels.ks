// Copyright 2026 The Synapse Authors.
// Licensed under the GPL-3.0 license (see LICENSE).
//
// feature_panels.ks - Linux SmackUI/Choc host for the five feature panels.
//
// The panel registry, scope gates, workspace rows, and view tree are pure
// Krypton (src/core/panel_model.k and src/core/panel_view.k) and are tested by
// test-core on any platform. This file is the thin Linux adapter: it owns the
// Wayland/Choc window, forwards input to the view hit-test, and paints text.
//
// Launch:
//   synapse-feature-panels [absoluteProfilePath identity context]
//
// With no arguments it opens Personal/Shield from XDG_DATA_HOME (or
// ~/.local/share)/synapse/profiles. A launcher may instead set
// SYNAPSE_PROFILE_PATH, SYNAPSE_IDENTITY, and SYNAPSE_CONTEXT.

import "k:choc_linux"
// The Linux ELF frontend only processes transitive imports one level deep, so
// the SmackUI and panel modules are imported directly here.
import "k:smack/geometry"
import "k:smack/view"
import "k:smack/compositor"
import "../../core/scope.k"
import "../../core/panel_model.k"
import "../../core/panel_view.k"

let panelWindow = ""
let panelScope = ""
let panelActive = "workspaces"
let panelRows = ""
let panelData = ""
let panelDataW = 0
let panelDataH = 0
let panelQuit = 0
let panelDirty = 1
let panelPointerDown = 0
let panelLastW = 0
let panelLastH = 0
let panelSelectedRow = 0

func panelShellQuote(value) {
    emit "'" + replace(value, "'", "'\\''") + "'"
}

func panelLinuxProfileRoot() {
    let data = environ("XDG_DATA_HOME")
    if startsWith(data, "/") != 1 {
        let userHome = environ("HOME")
        if startsWith(userHome, "/") != 1 { emit "" }
        data = userHome + "/.local/share"
    }
    emit data + "/synapse/profiles"
}

// Launcher arguments or environment, never a guessed shared profile. With no
// input this is the ordinary Personal/Shield scope for local development.
func panelScopeFromEnvironment() {
    let profile = environ("SYNAPSE_PROFILE_PATH")
    if profile != "" {
        let identity = environ("SYNAPSE_IDENTITY")
        if identity == "" { identity = "Personal" }
        let context = environ("SYNAPSE_CONTEXT")
        if context == "" { context = "Shield" }
        emit scopeFromPath("linux", profile, identity, context)
    }
    if argCount() == 3 {
        emit scopeFromPath("linux", arg(0), arg(1), arg(2))
    }
    if argCount() != 0 { emit "" }
    let root = panelLinuxProfileRoot()
    if root == "" { emit "" }
    emit currentScope("linux", root, "Personal", "Shield")
}

func panelLoadRows() {
    panelRows = ""
    panelData = ""
    if scopeValid(panelScope) != 1 { emit 0 }
    let path = scopeField(panelScope, "profilePath") + "/synapse/workspaces.json"
    if shellRun("test -f " + panelShellQuote(path)) != "0" { emit 0 }
    let doc = readFile(path)
    if doc == "" { emit 0 }
    panelRows = workspaceRows(doc)
    emit 1
}

func panelTextColor(role) {
    if role == "title"  { emit chocColor(235, 239, 247) }
    if role == "body"   { emit chocColor(190, 198, 212) }
    if role == "muted"  { emit chocColor(132, 141, 158) }
    if role == "accent" { emit chocColor(130, 177, 255) }
    if role == "danger" { emit chocColor(255, 120, 120) }
    if role == "success" { emit chocColor(120, 220, 160) }
    emit chocColor(220, 225, 235)
}

func panelDrawText(data) {
    let text = panelViewText(data)
    let n = lineCount(text)
    let i = 0
    while i < n {
        let line = getLine(text, i)
        let x = toInt(panelField(line, 0))
        let y = toInt(panelField(line, 1))
        let role = panelField(line, 2)
        let label = panelField(line, 3)
        if label != "" {
            chocDrawText(panelWindow, x, y, label, panelTextColor(role))
        }
        i += 1
    }
    emit 1
}

func panelRender() {
    if panelWindow == "" { emit 0 }
    let w = toInt(getField(panelWindow, "w"))
    let h = toInt(getField(panelWindow, "h"))
    if w <= 0 { w = 1100 }
    if h <= 0 { h = 720 }
    if panelData == "" || panelDataW != w || panelDataH != h {
        panelData = panelViewBuild(w, h, panelActive, panelScope, panelRows)
        panelDataW = w
        panelDataH = h
    }
    // The root view fills the whole window; a separate chocClear would paint
    // the same pixels twice and is unnecessary.
    panelViewDisplay(panelData, getField(panelWindow, "smack"))
    panelDrawText(panelData)
    panelLastW = w
    panelLastH = h
    chocPresent(panelWindow)
    emit 1
}

func panelSelect(id) {
    if panelValid(id) != 1 { emit 0 }
    panelActive = id
    panelSelectedRow = 0
    panelData = ""
    panelDirty = 1
    emit 1
}

func panelHandleAction(action) {
    if action == "" { emit 0 }
    if startsWith(action, "panel.") {
        emit panelSelect(substring(action, 6, len(action)))
    }
    if startsWith(action, "row.") {
        panelSelectedRow = toInt(substring(action, 4, len(action)))
        panelDirty = 1
        emit 1
    }
    emit 0
}

func panelClick(x, y) {
    let w = toInt(getField(panelWindow, "w"))
    let h = toInt(getField(panelWindow, "h"))
    let data = panelData
    if data == "" || panelDataW != w || panelDataH != h {
        data = panelViewBuild(w, h, panelActive, panelScope, panelRows)
    }
    let action = panelViewActionAt(data, x, y)
    if action == "" { emit 0 }
    panelHandleAction(action)
    emit 1
}

func panelOnKey(key, modifiers) {
    if key == 1 {                 // Esc
        panelQuit = 1
        emit 1
    }
    if key == 15 || key == 106 {  // Tab / Right
        panelActive = panelNext(panelActive, 1)
        panelSelectedRow = 0
        panelDirty = 1
        emit 1
    }
    if key == 105 {               // Left
        panelActive = panelNext(panelActive, -1)
        panelSelectedRow = 0
        panelDirty = 1
        emit 1
    }
    if key >= 2 && key <= 6 {     // 1..5 select panels
        panelSelect(panelIdAt(key - 2))
        emit 1
    }
    if key == 103 {               // Up
        panelSelectedRow = panelSelectRow(panelActive, panelRows, panelSelectedRow, -1)
        panelDirty = 1
        emit 1
    }
    if key == 108 {               // Down
        panelSelectedRow = panelSelectRow(panelActive, panelRows, panelSelectedRow, 1)
        panelDirty = 1
        emit 1
    }
    if key == 19 {                // R reloads workspaces.json
        panelLoadRows()
        panelDirty = 1
        emit 1
    }
    emit 0
}

just run {
    panelScope = panelScopeFromEnvironment()
    if panelScope == "" {
        print("Usage: synapse-feature-panels [absoluteProfilePath identity context]")
        exit(2)
    }
    panelLoadRows()
    panelWindow = chocWindow(chocSharedApp(), "Synapse Feature Panels", 1100, 720)
    panelWindow = chocOnKey(panelWindow, funcptr(panelOnKey))
    panelRender()
    while panelQuit == 0 {
        panelWindow = chocPumpEvents(panelWindow)
        if toInt(getField(panelWindow, "lastButtonState")) == 1 && panelPointerDown == 0 {
            panelPointerDown = 1
            if toInt(getField(panelWindow, "lastButton")) == 272 {
                panelClick(
                    toInt(getField(panelWindow, "pointerX")),
                    toInt(getField(panelWindow, "pointerY"))
                )
            }
            // Consume every press: a release coalesced into the same pump
            // batch must not leave the button latched forever.
            panelWindow = setField(panelWindow, "lastButtonState", 0)
        }
        if toInt(getField(panelWindow, "lastButtonState")) == 0 { panelPointerDown = 0 }
        let w = toInt(getField(panelWindow, "w"))
        let h = toInt(getField(panelWindow, "h"))
        if w != panelLastW || h != panelLastH { panelDirty = 1 }
        if panelDirty == 1 {
            panelDirty = 0
            panelRender()
        }
    }
}
