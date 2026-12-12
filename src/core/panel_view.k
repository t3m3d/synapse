// Copyright 2026 The Synapse Authors.
// Licensed under the GPL-3.0 license (see LICENSE).
//
// panel_view.k - SmackUI view tree for the five Synapse feature panels.
//
// This module is pure Krypton and renders on any platform with SmackUI. The
// Linux Choc adapter draws the returned view tree onto the window's
// SmackSurface and then paints the returned text records with chocDrawText.
// Text is kept out of the view tree because SmackUI views carry only a
// background color; roles ("title", "body", "muted", "accent", "danger") let
// each host choose its own font and exact color.
//
// Text record format, one per line:
//   x <tab> y <tab> role <tab> text
//
// All panel text is ASCII so the Linux bitmap font can draw every byte.

import "k:smack/geometry"
import "k:smack/view"
import "k:smack/compositor"
import "panel_model.k"

// ── palette ──────────────────────────────────────────────────────

func _panelBg()        { emit colorRGB(18, 20, 24) }
func _panelHeader()    { emit colorRGB(21, 24, 30) }
func _panelSidebar()   { emit colorRGB(24, 27, 33) }
func _panelContent()   { emit colorRGB(27, 30, 37) }
func _panelNav()       { emit colorRGB(28, 31, 38) }
func _panelNavActive() { emit colorRGB(38, 48, 66) }
func _panelNavOff()    { emit colorRGB(25, 28, 34) }
func _panelRow()       { emit colorRGB(31, 35, 43) }
func _panelRowActive() { emit colorRGB(36, 47, 66) }

// Eight fixed workspace colors (F1.2). Unknown names fall back to slate.
func panelWorkspaceColor(name) {
    if name == "blue"   { emit colorRGB(96, 165, 250) }
    if name == "green"  { emit colorRGB(74, 222, 128) }
    if name == "amber"  { emit colorRGB(251, 191, 36) }
    if name == "violet" { emit colorRGB(167, 139, 250) }
    if name == "rose"   { emit colorRGB(251, 113, 133) }
    if name == "teal"   { emit colorRGB(45, 212, 191) }
    if name == "orange" { emit colorRGB(251, 146, 60) }
    emit colorRGB(148, 163, 184)
}

// ── text records ─────────────────────────────────────────────────

func _panelTextLine(x, y, role, value) {
    if value == "" { emit "" }
    emit toInt(x) + "\t" + toInt(y) + "\t" + role + "\t" + value
}

func _panelTextAppend(out, line) {
    if line == "" { emit out }
    if out == "" { emit line }
    emit out + "\n" + line
}

func panelTextField(line, index) { emit panelField(line, index) }

// ── construction ─────────────────────────────────────────────────

// Returns a struct: { root, text, panel }. `rows` is the output of
// workspaceRows() in panel_model.k.
func panelViewBuild(width, height, panel, scope, rows) {
    let w = toInt(width)
    let h = toInt(height)
    if w < 640 { w = 640 }
    if h < 480 { h = 480 }

    let active = panel
    if panelValid(active) != 1 { active = "workspaces" }

    let root = smackView(0, 0, w, h, _panelBg())
    let text = ""

    // Content card first so the sidebar and header paint in front of it.
    let cx = 252
    let cw = w - cx - 24
    if cw < 220 { cw = 220 }
    let cy = 80
    let ch = h - cy - 24
    if ch < 200 { ch = 200 }
    let content = smackView(cx, cy, cw, ch, _panelContent())
    root = smackAddSubview(root, content)

    let sidebar = smackView(0, 64, 236, h - 64, _panelSidebar())
    root = smackAddSubview(root, sidebar)

    let header = smackView(0, 0, w, 64, _panelHeader())
    root = smackAddSubview(root, header)

    // Header: product name, panel count, active scope badge.
    text = _panelTextAppend(text, _panelTextLine(24, 24, "title", "Synapse feature panels"))
    let badge = panelContextBadge(scope)
    let badgeX = w - 24 - len(badge) * 8
    if badgeX < 300 { badgeX = 300 }
    text = _panelTextAppend(text, _panelTextLine(badgeX, 24, "accent", badge))

    // Sidebar navigation.
    text = _panelTextAppend(text, _panelTextLine(24, 78, "muted", "FEATURES"))
    let i = 0
    while i < panelCount() {
        let id = panelIdAt(i)
        let enabled = panelNavEnabled(id, scope)
        let bg = _panelNav()
        let role = "body"
        if id == active { bg = _panelNavActive()  role = "accent" }
        if enabled != 1 { bg = _panelNavOff()  role = "muted" }
        let navY = 92 + i * 56
        let item = smackView(16, navY, 204, 44, bg)
        item = smackSetTag(item, panelTagNavBase() + i)
        root = smackAddSubview(root, item)
        let label = (i + 1) + "  " + panelLabel(id)
        text = _panelTextAppend(text, _panelTextLine(30, navY + 14, role, label))
        i += 1
    }

    // Content heading.
    text = _panelTextAppend(text, _panelTextLine(cx + 24, cy + 24, "title", panelLabel(active)))
    text = _panelTextAppend(text, _panelTextLine(cx + 24, cy + 46, "muted", panelSubtitle(active)))

    let bodyY = cy + 88
    let gate = panelGateMessage(active, scope)
    let rowCount = workspaceRowCount(rows)
    let maxRows = (ch - 138) / 60
    if maxRows < 1 { maxRows = 1 }

    if active == "workspaces" && rowCount > 0 {
        let shown = 0
        while shown < rowCount && shown < maxRows {
            let rendered = _panelWorkspaceRow(root, text, cx, cw, bodyY, shown, rows)
            root = getField(rendered, "root")
            text = getField(rendered, "text")
            shown += 1
        }
        if rowCount > shown {
            text = _panelTextAppend(
                text,
                _panelTextLine(
                    cx + 24,
                    bodyY + shown * 60 + 4,
                    "muted",
                    "+" + (rowCount - shown) + " more workspaces"
                )
            )
        }
    } else {
        let empty = panelEmptyMessage(active, scope, rows)
        let detail = panelEmptyDetail(active, scope)
        let emptyRole = "body"
        if gate != "" { emptyRole = "danger" }
        text = _panelTextAppend(text, _panelTextLine(cx + 24, bodyY, emptyRole, empty))
        text = _panelTextAppend(text, _panelTextLine(cx + 24, bodyY + 24, "muted", detail))
    }

    // Footer: the shared local-only promise.
    text = _panelTextAppend(
        text,
        _panelTextLine(cx + 24, cy + ch - 32, "muted", "Local only. No cloud, sync, telemetry, or AI.")
    )

    // Sidebar footer: scope is visible on every panel.
    text = _panelTextAppend(text, _panelTextLine(24, h - 58, "muted", "ACTIVE SCOPE"))
    text = _panelTextAppend(text, _panelTextLine(24, h - 38, "body", badge))

    let data = structNew()
    data = setField(data, "root", root)
    data = setField(data, "text", text)
    data = setField(data, "panel", active)
    emit data
}

// Adds one workspace row and its color dot. The dot carries the same tag as
// the row so a click on either resolves to the same row action.
func _panelWorkspaceRow(root, text, cx, cw, bodyY, index, rows) {
    let row = workspaceRowAt(rows, index)
    let rowY = bodyY + index * 60
    let active = workspaceRowActive(row)
    let bg = _panelRow()
    if active == 1 { bg = _panelRowActive() }
    let rowView = smackView(cx + 16, rowY, cw - 32, 52, bg)
    rowView = smackSetTag(rowView, panelTagRowBase() + index)
    root = smackAddSubview(root, rowView)

    let dot = smackView(cx + 30, rowY + 20, 12, 12, panelWorkspaceColor(workspaceRowColor(row)))
    dot = smackSetTag(dot, panelTagRowBase() + index)
    root = smackAddSubview(root, dot)

    let nameRole = "body"
    if active == 1 { nameRole = "accent" }
    let name = workspaceRowName(row)
    let meta = workspaceRowTabs(row) + " tabs"
    if active == 1 { meta = meta + "  -  active" }
    text = _panelTextAppend(text, _panelTextLine(cx + 54, rowY + 9, nameRole, name))
    text = _panelTextAppend(text, _panelTextLine(cx + 54, rowY + 28, "muted", meta))
    if active == 1 {
        text = _panelTextAppend(text, _panelTextLine(cx + cw - 78, rowY + 18, "accent", "ACTIVE"))
    }
    let result = structNew()
    result = setField(result, "root", root)
    result = setField(result, "text", text)
    emit result
}

func panelViewRoot(data) {
    if data == "" { emit "" }
    emit getField(data, "root")
}

func panelViewText(data) {
    if data == "" { emit "" }
    emit getField(data, "text")
}

func panelViewPanel(data) {
    if data == "" { emit "" }
    emit getField(data, "panel")
}

// Paint the view tree into a SmackSurface (the Choc window already owns one).
//
// This mirrors smackViewDisplayRect's painter order but writes the solid-color
// bytes directly. The stock compositor parses the color string once per pixel
// (four split() allocations); a full 1100x720 frame allocates about 200 MB,
// which trips Krypton's allocation cap on the second frame. Panel colors are
// opaque, so the direct path is exact and allocates only a few bytes.
func panelViewDisplay(data, surface) {
    let root = panelViewRoot(data)
    if root == "" { emit 0 }
    _panelDisplayView(root, surface, 0, 0)
    emit 1
}

func _panelDisplayView(v, surface, ax, ay) {
    if v == "" { emit 0 }
    let fx = toInt(ax) + smackX(v)
    let fy = toInt(ay) + smackY(v)
    panelSurfaceFill(surface, fx, fy, smackWidth(v), smackHeight(v), smackBg(v))
    let n = smackSubviewCount(v)
    let i = n - 1
    while i >= 0 {
        _panelDisplayView(smackGetSubviewAt(v, i), surface, fx, fy)
        i -= 1
    }
    emit 1
}

// Opaque fast fill for a SmackSurface. Exact color match; alpha < 255 uses the
// same source-over math as the compositor.
func panelSurfaceFill(surface, rx, ry, rw, rh, col) {
    if surface == "" { emit 0 }
    if toInt(rw) <= 0 || toInt(rh) <= 0 { emit 0 }
    let sw = smackSurfaceWidth(surface)
    let sh = smackSurfaceHeight(surface)
    let x0 = toInt(rx)
    let y0 = toInt(ry)
    if x0 < 0 { x0 = 0 }
    if y0 < 0 { y0 = 0 }
    let x1 = toInt(rx) + toInt(rw)
    let y1 = toInt(ry) + toInt(rh)
    if x1 > sw { x1 = sw }
    if y1 > sh { y1 = sh }
    if x1 <= x0 || y1 <= y0 { emit 0 }
    let r = colorRed(col)
    let g = colorGreen(col)
    let b = colorBlue(col)
    let a = colorAlpha(col)
    let buf = smackSurfaceBuffer(surface)
    let y = y0
    while y < y1 {
        let x = x0
        while x < x1 {
            let off = (y * sw + x) * 4
            if a == 255 || a == 0 {
                bufSetByte(buf, off, r)
                bufSetByte(buf, off + 1, g)
                bufSetByte(buf, off + 2, b)
                bufSetByte(buf, off + 3, a)
            } else {
                let src = a + 1
                let inv = 256 - src
                let dr = bufGetByte(buf, off)
                let dg = bufGetByte(buf, off + 1)
                let db = bufGetByte(buf, off + 2)
                bufSetByte(buf, off, (r * src + dr * inv + 128) / 256)
                bufSetByte(buf, off + 1, (g * src + dg * inv + 128) / 256)
                bufSetByte(buf, off + 2, (b * src + db * inv + 128) / 256)
                bufSetByte(buf, off + 3, 255)
            }
            x += 1
        }
        y += 1
    }
    emit 1
}

// Resolve a click/tap at (x, y) in window coordinates to a stable action.
func panelViewActionAt(data, x, y) {
    let root = panelViewRoot(data)
    if root == "" { emit "" }
    let hit = smackHitTest(root, point(toInt(x), toInt(y)))
    if hit == "" { emit "" }
    emit panelActionForTag(smackTag(hit))
}
