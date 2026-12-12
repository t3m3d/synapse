#!/usr/bin/env kr

import "../src/core/privacy.k"
import "../src/core/i2p.k"
import "../src/core/navigation.k"
import "../src/core/extensions.k"
import "../src/core/scope.k"
import "../src/core/panel_model.k"
import "../src/core/panel_view.k"
import "k:smack/geometry"
import "k:smack/view"
import "k:smack/compositor"
import "../src/bridge/protocol.k"
import "../src/bridge/native_messaging.k"

func expect(actual, expected, name) {
    if actual != expected {
        printErr("FAIL " + name + ": expected " + expected + ", got " + actual)
        exit(1)
    }
    emit "1"
}

just run {
    print("Running privacy contracts...")
    let shield = privacyPolicy("shield")
    expect(privacyPolicyValue(shield, "route"), "direct", "shield route")
    expect(privacyPolicyValue(shield, "telemetry"), "deny", "telemetry disabled")
    expect(privacyPolicyValue(shield, "partitionStorage"), "1", "storage partitioned")

    let tor = privacyPolicy("tor")
    expect(privacyPolicyValue(tor, "route"), "tor", "tor route")
    expect(privacyPolicyValue(tor, "routeFallback"), "deny", "tor fallback denied")
    expect(privacyPolicyValue(tor, "persistent"), "0", "tor ephemeral")

    let i2p = privacyPolicy("i2p")
    expect(privacyPolicyValue(i2p, "route"), "i2p", "i2p route")
    expect(privacyPolicyValue(i2p, "routeFallback"), "deny", "i2p fallback denied")
    expect(privacyPolicyValue(i2p, "persistent"), "1", "i2p profile is durable")
    expect(privacyPolicyValue(i2p, "webrtc"), "deny", "i2p WebRTC denied")
    expect(privacyPolicyValue(i2p, "httpsOnly"), "0", "i2p permits HTTP services")
    expect(privacyPolicyValue(i2p, "extensionAccess"), "install-disabled", "i2p installs disabled")
    expect(privacyPolicyValue(i2p, "externalProtocols"), "blocked-by-default", "i2p external protocols")
    expect(
        privacyPolicyValue(i2p, "clearnet"),
        "i2p-outproxy-only",
        "i2p clearnet requires router outproxy"
    )

    print("Running I2P+ profile contracts...")
    expect(i2pProxyHost(), "127.0.0.1", "i2p proxy host")
    expect(i2pProxyPort(), "4444", "i2p proxy port")
    expect(i2pRouterHomeUrl(), "http://127.0.0.1:7657", "i2p router home")
    expect(i2pSubscriptionsUrl(), "http://127.0.0.1:7657/susidns/subscriptions", "i2p subscriptions")
    expect(i2pPlusHostsUrl(), "http://skank.i2p/hosts.txt", "i2p plus address-book feed")
    expect(i2pStartUrl("home"), i2pRouterHomeUrl(), "default i2p start page")
    expect(i2pStartUrl("subscriptions"), i2pSubscriptionsUrl(), "known local subscriptions route")
    expect(i2pStartUrl("https://attacker.invalid"), i2pRouterHomeUrl(), "unknown start route rejected")
    expect(i2pProfileFolder("personal"), "synapse-i2p-personal", "i2p profile folder")
    let i2pPrefs = i2pUserPrefs()
    if !contains(i2pPrefs, i2pRouterHomeUrl()) {
        printErr("FAIL I2P startup homepage must use the local router console")
        exit(1)
    }
    if !contains(i2pPrefs, "network.proxy.type\", 1") ||
       !contains(i2pPrefs, "network.proxy.http\", \"127.0.0.1\"") ||
       !contains(i2pPrefs, "network.proxy.http_port\", 4444") ||
       !contains(i2pPrefs, "network.proxy.ssl\", \"127.0.0.1\"") ||
       !contains(i2pPrefs, "network.proxy.ssl_port\", 4444") ||
       !contains(i2pPrefs, "network.proxy.socks\", \"\"") ||
       !contains(i2pPrefs, "network.proxy.socks_port\", 0") ||
       !contains(i2pPrefs, "network.proxy.no_proxies_on\", \"127.0.0.1\"") ||
       !contains(i2pPrefs, "network.proxy.allow_hijacking_localhost\", true") ||
       !contains(i2pPrefs, "network.proxy.testing_localhost_is_secure_when_hijacked\", false") ||
       !contains(i2pPrefs, "network.proxy.failover_direct\", false") ||
       !contains(i2pPrefs, "network.proxy.allow_bypass\", false") ||
       !contains(i2pPrefs, "network.dns.disabled\", true") ||
       !contains(i2pPrefs, "network.trr.mode\", 5") ||
       !contains(i2pPrefs, "network.http.http3.enable\", false") ||
       !contains(i2pPrefs, "network.webtransport.enabled\", false") ||
       !contains(i2pPrefs, "media.peerconnection.enabled\", false") ||
       !contains(i2pPrefs, "dom.security.https_only_mode\", false") ||
       !contains(i2pPrefs, "keyword.enabled\", false") ||
       !contains(i2pPrefs, "browser.fixup.domainsuffixwhitelist.i2p\", true") ||
       !contains(i2pPrefs, "network.protocol-handler.external-default\", false") ||
       !contains(i2pPrefs, "xpinstall.enabled\", false") {
        printErr("FAIL I2P+ user.js is missing a fail-closed preference")
        exit(1)
    }

    let blackout = privacyPolicy("blackout")
    expect(privacyPolicyValue(blackout, "route"), "tor", "blackout route")
    expect(privacyPolicyValue(blackout, "clipboard"), "deny", "blackout clipboard")
    expect(privacyPolicyValue(blackout, "extensionAccess"), "deny", "blackout extensions")
    expect(privacyPolicyValue(blackout, "downloads"), "quarantine", "blackout downloads")
    expect(privacyIsCertified("blackout"), "0", "no false certification")

    print("Running navigation contracts...")
    expect(normalizeNavigation("example.com"), "https://example.com", "host normalization")
    expect(normalizeNavigation("javascript:alert(1)"), "synapse://blocked", "unsafe scheme")
    expect(normalizeNavigation("private search"), "synapse://search?q=private search", "search")

    print("Running extension contracts...")
    expect(extensionFamily("privacy.xpi"), "webextension", "Firefox extension")
    expect(extensionFamily("notes.sxp"), "unsupported", "future Synapse extension")
    expect(
        extensionInstallDecision("webextension", "0", "0"),
        "deny:signature-required",
        "unsigned release extension"
    )
    expect(
        extensionInstallDecision("webextension", "0", "1"),
        "allow:isolated-developer-profile",
        "developer extension"
    )
    expect(synapseExtensionRuntimeAvailable(), "0", "Synapse runtime deferred")

    print("Running scope contracts...")
    let winRoot = "C:\\Users\\brian\\AppData\\Local\\Synapse\\Profiles"
    let winShield = currentScope("windows", winRoot, "Personal", "Shield")
    expect(scopeField(winShield, "identity"), "personal", "scope Windows identity")
    expect(scopeField(winShield, "context"), "shield", "scope Windows context")
    expect(
        scopeField(winShield, "profilePath"),
        winRoot + "\\synapse-personal",
        "scope Windows shield profile path"
    )

    let winTor = currentScope("windows", winRoot, "Personal", "Tor")
    expect(
        scopeField(winTor, "profilePath"),
        winRoot + "\\synapse-tor-personal",
        "scope Windows tor profile path"
    )

    let macRoot = "/Users/brian/Library/Application Support/Synapse/Profiles"
    let macI2p = currentScope("macos", macRoot, "Work", "I2P")
    expect(scopeField(macI2p, "identity"), "work", "scope macOS identity")
    expect(scopeField(macI2p, "context"), "i2p", "scope macOS context")
    expect(
        scopeField(macI2p, "profilePath"),
        macRoot + "/synapse-i2p-work",
        "scope macOS i2p profile path"
    )
    expect(
        scopeContextLabel(scopeField(macI2p, "context")),
        "I2P",
        "scope context indicator label"
    )

    expect(currentScope("windows", winRoot, "Personal", "Unknown"), "", "scope unknown context rejected")
    expect(currentScope("windows", winRoot, "Unknown", "Shield"), "", "scope unknown identity rejected")
    expect(currentScope("plan9", winRoot, "Personal", "Shield"), "", "scope unknown platform rejected")
    expect(currentScope("windows", "", "Personal", "Shield"), "", "scope empty root rejected")
    expect(currentScope("windows", "relative-root", "Personal", "Shield"), "", "scope relative root rejected")

    let appScope = currentScope("macos", macRoot, "app:example-notes", "Shield")
    expect(scopeField(appScope, "identity"), "app:example-notes", "scope app identity accepted")
    expect(
        scopeField(appScope, "profilePath"),
        macRoot + "/synapse-app-example-notes",
        "scope app profile path"
    )
    expect(currentScope("macos", macRoot, "app:Bad Slug", "Shield"), "", "scope invalid app identity rejected")

    let torPath = "/private/tmp/synapse-tor-personal"
    let torScope = scopeFromPath("macos", torPath, "Personal", "Tor")
    expect(scopeField(torScope, "profilePath"), torPath, "scope launch path preserved")
    expect(scopeFromPath("macos", "relative/path", "Personal", "Tor"), "", "scope relative macOS path rejected")
    expect(scopeFromPath("windows", "relative\\path", "Personal", "Shield"), "", "scope relative Windows path rejected")
    expect(
        scopeValid(scopeFromPath("windows", "C:\\Profiles\\synapse-personal", "Personal", "Shield")),
        1,
        "scope absolute Windows path accepted"
    )

    expect(scopeRequire(torScope, "shield"), "context.forbidden", "shield-only method refused in tor")
    expect(scopeRequire(torScope, "*"), "ok", "any-context method allowed in tor")
    expect(scopeCheckMethod(torScope, "torrent.add"), "context.forbidden", "torrent method refused in tor")
    expect(scopeCheckMethod(winShield, "torrent.add"), "ok", "torrent method allowed in shield")
    expect(scopeCheckMethod(torScope, "workspace.list"), "ok", "workspace method allowed in own scope")
    expect(scopeCheckMethod(torScope, "vault.unlock"), "ok", "vault method allowed in own scope")
    expect(scopeCheckMethod(torScope, "bogus.method"), "protocol.unknown_method", "unknown method family refused")
    expect(scopeCheckMethod("", "host.ping"), "context.forbidden", "missing scope refused")
    expect(
        scopeSameContext(torScope, scopeFromPath("macos", "/private/tmp/other", "Work", "Tor")),
        1,
        "same context matches"
    )
    expect(scopeSameContext(torScope, winShield), 0, "different context refused")

    expect(contains(scopeJson(winShield), "\"profilePath\":\""), 1, "scope json has profile path")
    expect(contains(scopeJson(winShield), "C:\\\\Users"), 1, "scope json escapes backslashes")
    expect(scopeJson(""), "", "scope json refuses an empty scope")

    print("Running panel contracts...")
    let linuxRoot = "/home/brian/.local/share/synapse/profiles"
    let linuxShield = currentScope("linux", linuxRoot, "Personal", "Shield")
    expect(
        scopeField(linuxShield, "profilePath"),
        linuxRoot + "/synapse-personal",
        "scope Linux shield profile path"
    )
    expect(scopeValid(linuxShield), 1, "scope Linux scope valid")
    expect(
        currentScope("linux", "relative/root", "Personal", "Shield"),
        "",
        "scope Linux relative root rejected"
    )

    expect(panelCount(), 5, "panel registry count")
    expect(panelIdAt(0), "workspaces", "panel first id")
    expect(panelIdAt(4), "pgp", "panel last id")
    expect(panelLabel("vault"), "Vault", "panel vault label")
    expect(panelValid("pgp"), 1, "panel pgp valid")
    expect(panelValid("history"), 0, "panel unknown id rejected")
    expect(panelNext("workspaces", 1), "vault", "panel next")
    expect(panelNext("workspaces", -1), "pgp", "panel previous wraps")
    expect(panelContextBadge(winShield), "Shield / Personal", "panel context badge")
    expect(panelContextBadge(""), "No context", "panel missing scope badge")
    expect(panelGateMessage("torrents", winShield), "", "panel torrents allowed in shield")
    expect(
        panelGateMessage("torrents", torScope),
        "Torrents are disabled in this context. Switch to a Shield workspace to use torrents.",
        "panel torrents refused outside shield"
    )
    expect(panelGateMessage("vault", torScope), "", "panel vault allowed in tor")
    expect(panelGateMessage("torrents", ""), "The active scope is unavailable.", "panel missing scope refused")
    expect(panelNavEnabled("torrents", torScope), 0, "panel torrents nav disabled in tor")
    expect(panelNavEnabled("torrents", winShield), 1, "panel torrents nav enabled in shield")

    let wsDoc = "{\"version\":1,\"activeWorkspaceId\":\"w2\",\"workspaces\":[" +
        "{\"id\":\"w1\",\"name\":\"Research\",\"color\":\"blue\",\"icon\":\"book\",\"tabCount\":3}," +
        "{\"id\":\"w2\",\"name\":\"Work\",\"color\":\"green\",\"icon\":\"briefcase\",\"tabCount\":5}]}"
    let wsRows = workspaceRows(wsDoc)
    expect(workspaceRowCount(wsRows), 2, "panel workspace row count")
    expect(workspaceRowId(workspaceRowAt(wsRows, 0)), "w1", "panel workspace id")
    expect(workspaceRowName(workspaceRowAt(wsRows, 0)), "Research", "panel workspace name")
    expect(workspaceRowColor(workspaceRowAt(wsRows, 0)), "blue", "panel workspace color")
    expect(workspaceRowActive(workspaceRowAt(wsRows, 1)), 1, "panel active workspace")
    expect(workspaceRowTabs(workspaceRowAt(wsRows, 1)), 5, "panel workspace tab count")
    expect(workspaceRowsActiveId(wsRows), "w2", "panel active workspace id")
    expect(workspaceRows(""), "", "panel empty workspace document")
    expect(workspaceRows("{\"workspaces\":[]}"), "", "panel empty workspace list")
    expect(workspaceUrlSavable("https://example.com"), 1, "panel https url savable")
    expect(workspaceUrlSavable("http://example.com"), 1, "panel http url savable")
    expect(workspaceUrlSavable("about:config"), 0, "panel about url rejected")
    expect(workspaceUrlSavable("file:///tmp/notes"), 0, "panel file url rejected")
    expect(workspaceUrlSavable("data:text/html,x"), 0, "panel data url rejected")
    expect(workspaceUrlSavable("javascript:alert(1)"), 0, "panel script url rejected")
    expect(workspaceColorValid("violet"), 1, "panel workspace color valid")
    expect(workspaceColorValid("neon"), 0, "panel workspace color unknown")
    expect(workspaceIconValid("shield"), 1, "panel workspace icon valid")
    expect(workspaceIconValid("skull"), 0, "panel workspace icon unknown")
    expect(panelField("a\tb\tc", 1), "b", "panel tab field")
    expect(panelField("a\tb\tc", 3), "", "panel tab field out of range")
    expect(panelField("", 0), "", "panel tab field empty")

    let panelData = panelViewBuild(1100, 720, "workspaces", winShield, wsRows)
    let panelRoot = panelViewRoot(panelData)
    expect(smackWidth(panelRoot), 1100, "panel view width")
    expect(smackHeight(panelRoot), 720, "panel view height")
    expect(panelViewPanel(panelData), "workspaces", "panel view active id")
    expect(panelViewActionAt(panelData, 40, 120), "panel.workspaces", "panel nav workspaces hit")
    expect(panelViewActionAt(panelData, 40, 160), "panel.vault", "panel nav vault hit")
    expect(panelViewActionAt(panelData, 40, 272), "panel.apps", "panel nav apps hit")
    expect(panelViewActionAt(panelData, 400, 190), "row.0", "panel workspace row hit")
    expect(panelViewActionAt(panelData, 10, 10), "", "panel header not clickable")
    let panelText = panelViewText(panelData)
    expect(contains(panelText, "Research"), 1, "panel text workspace name")
    expect(contains(panelText, "5 tabs"), 1, "panel text workspace tab count")
    expect(contains(panelText, "ACTIVE"), 1, "panel text active marker")
    expect(contains(panelText, "Shield / Personal"), 1, "panel text context badge")

    let emptyPanel = panelViewBuild(1100, 720, "workspaces", winShield, "")
    expect(contains(panelViewText(emptyPanel), "No workspaces yet."), 1, "panel empty workspace text")
    let torPanel = panelViewBuild(1100, 720, "torrents", torScope, "")
    expect(
        contains(panelViewText(torPanel), "Torrents are disabled in this context."),
        1,
        "panel torrents gate text"
    )
    expect(contains(panelViewText(torPanel), "Tor / Personal"), 1, "panel torrents tor badge")
    let vaultPanel = panelViewBuild(1100, 720, "vault", torScope, "")
    expect(contains(panelViewText(vaultPanel), "Vault is locked."), 1, "panel vault empty text")
    let appsPanel = panelViewBuild(1100, 720, "apps", winShield, "")
    expect(contains(panelViewText(appsPanel), "No installed apps."), 1, "panel apps empty text")
    let pgpPanel = panelViewBuild(1100, 720, "pgp", winShield, "")
    expect(contains(panelViewText(pgpPanel), "No PGP keys yet."), 1, "panel pgp empty text")
    let shieldTorrents = panelViewBuild(1100, 720, "torrents", winShield, "")
    expect(
        contains(panelViewText(shieldTorrents), "Torrents are disabled"),
        0,
        "panel torrents no gate in shield"
    )
    let noScopePanel = panelViewBuild(1100, 720, "torrents", "", "")
    expect(
        contains(panelViewText(noScopePanel), "The active scope is unavailable."),
        1,
        "panel missing scope text"
    )

    let panelSurface = smackSurface(32, 32)
    expect(panelViewDisplay(panelData, panelSurface), 1, "panel view display")
    expect(
        smackSurfacePixel(panelSurface, 0, 0),
        colorRGB(21, 24, 30),
        "panel view paints header"
    )
    let fillSurface = smackSurface(8, 8)
    expect(
        panelSurfaceFill(fillSurface, 0, 0, 8, 8, colorRGB(1, 2, 3)),
        1,
        "panel fast fill draws"
    )
    expect(
        smackSurfacePixel(fillSurface, 7, 7),
        colorRGB(1, 2, 3),
        "panel fast fill color"
    )
    expect(
        panelSurfaceFill(fillSurface, 6, 6, 8, 8, colorRGB(9, 8, 7)),
        1,
        "panel fast fill clips"
    )
    expect(
        smackSurfacePixel(fillSurface, 7, 7),
        colorRGB(9, 8, 7),
        "panel fast fill clipped color"
    )
    let compareRoot = smackView(0, 0, 16, 16, colorRGB(10, 20, 30))
    compareRoot = smackAddSubview(compareRoot, smackView(2, 2, 4, 4, colorRGB(200, 10, 10)))
    let fastSurface = smackSurface(16, 16)
    let stockSurface = smackSurface(16, 16)
    _panelDisplayView(compareRoot, fastSurface, 0, 0)
    smackViewDisplayRect(compareRoot, stockSurface, 0, 0)
    expect(
        smackSurfacePixel(fastSurface, 3, 3),
        smackSurfacePixel(stockSurface, 3, 3),
        "panel fast fill matches compositor child"
    )
    expect(
        smackSurfacePixel(fastSurface, 10, 10),
        smackSurfacePixel(stockSurface, 10, 10),
        "panel fast fill matches compositor background"
    )

    print("Running bridge contracts...")
    let command = bridgeNavigate("req-1", "tab-1", "https://example.com")
    if !contains(command, "\"type\":\"tab.navigate\"") {
        printErr("FAIL bridge navigate command")
        exit(1)
    }

    print("Running native-messaging contracts...")
    let nmBody = nmRequest("host.ping", "req-1", "{\"nonce\":\"abc\"}")
    let nmBodyLen = len(nmBody)
    let nmFrame1 = nmFrame(nmBody)
    expect(nmUnframe(nmFrame1, nmBodyLen + 4), nmBody, "native-messaging round-trip")
    expect(nmFrameLength(nmFrame1), nmBodyLen, "native-messaging length prefix")
    expect(
        nmBytesEqual(nmFrame1, nmBodyLen + 4, nmFrame(nmUnframe(nmFrame1, nmBodyLen + 4)), nmBodyLen + 4),
        1,
        "native-messaging re-encode identical"
    )

    expect(nmUnframe(nmFrame1, 3), "", "native-messaging truncated frame rejected")

    let nmUtf8Body = "{\"name\":\"café 日本語 😀\"}"
    let nmUtf8Frame = nmFrame(nmUtf8Body)
    expect(nmUnframe(nmUtf8Frame, len(nmUtf8Body) + 4), nmUtf8Body, "native-messaging UTF-8 round-trip")
    expect(
        nmBytesEqual(nmUtf8Frame, len(nmUtf8Body) + 4, nmFrame(nmUtf8Body), len(nmUtf8Body) + 4),
        1,
        "native-messaging UTF-8 bytes preserved"
    )

    let nmOversized = bufNew(4)
    nmSetU32LE(nmOversized, 0, 1048577)
    expect(nmUnframe(nmOversized, 4), "", "native-messaging oversized frame rejected")

    let nmPing = nmHandleScoped(nmRequest("host.ping", "req-2", "{}"), "host.ping", winShield)
    expect(contains(nmPing, "\"ok\":true"), 1, "native-messaging ping ok")
    expect(contains(nmPing, "\"pong\":true"), 1, "native-messaging ping payload")

    let nmUnknown = nmHandleScoped(nmRequest("vault.unlock", "req-3", "{}"), "host.ping", winShield)
    expect(contains(nmUnknown, "\"ok\":false"), 1, "native-messaging unknown method rejected")
    expect(contains(nmUnknown, "protocol.unknown_method"), 1, "native-messaging unknown method code")

    let nmVersion = "{\"protocol\":2,\"method\":\"host.ping\",\"requestId\":\"req-4\",\"payload\":{}}"
    expect(nmValidate(nmVersion, "host.ping"), "protocol.version", "native-messaging version mismatch rejected")

    let nmArrayPayload = nmRequest("host.ping", "req-5", "[]")
    expect(nmValidate(nmArrayPayload, "host.ping"), "protocol.payload", "native-messaging non-object payload rejected")

    let nmDisallowed = nmHandleScoped(nmRequest("workspace.list", "req-6", "{}"), "host.ping", winShield)
    expect(contains(nmDisallowed, "protocol.unknown_method"), 1, "native-messaging disallowed feature method rejected")

    let nmTorrentRefusal = nmHandleScoped(nmRequest("torrent.add", "req-7", "{}"), "torrent.add", torScope)
    expect(contains(nmTorrentRefusal, "\"ok\":false"), 1, "tor-scoped torrent request refused")
    expect(contains(nmTorrentRefusal, "\"code\":\"context.forbidden\""), 1, "tor-scoped torrent error code")

    let nmPingTor = nmHandleScoped(nmRequest("host.ping", "req-8", "{}"), "host.ping", torScope)
    expect(contains(nmPingTor, "\"ok\":true"), 1, "native-messaging ping allowed in tor scope")

    let nmScopeReply = nmHandleScoped(nmRequest("host.scope", "req-9", "{}"), "host.scope", macI2p)
    expect(contains(nmScopeReply, "\"context\":\"i2p\""), 1, "native-messaging host.scope context")
    expect(contains(nmScopeReply, "\"identity\":\"work\""), 1, "native-messaging host.scope identity")
    expect(contains(nmScopeReply, "synapse-i2p-work"), 1, "native-messaging host.scope profile path")

    let nmNoScope = nmHandleScoped(nmRequest("host.ping", "req-10", "{}"), "host.ping", "")
    expect(contains(nmNoScope, "context.forbidden"), 1, "native-messaging missing scope refuses ping")

    print("Synapse core contracts passed")
}
