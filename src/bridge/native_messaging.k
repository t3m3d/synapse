// Copyright 2026 The Synapse Authors.
// Licensed under the GPL-3.0 license (see LICENSE).
//
// native_messaging.k — Firefox native-messaging framing and the Synapse
// protocol v1 envelope. Pure Krypton: no network, no file I/O, no environment
// access. The host passes already-authorized scope in its launch arguments;
// nothing here reads a page-controlled value.
//
// Wire format: 4-byte little-endian body length followed by UTF-8 JSON.
// Request:  {"protocol":1,"method":"feature.verb","requestId":"...","payload":{}}
// Response: {"protocol":1,"requestId":"...","ok":true,"result":{}}
//           {"protocol":1,"requestId":"...","ok":false,"error":{"code":"...","message":"..."}}
//
// Frames are raw `bufNew` buffers because the host writes them to a pipe with a
// byte count. `nmFrame` returns the buffer; `nmFrameLength` returns the declared
// body length, so a frame's total size is `nmFrameLength(frame) + 4`.

import "../core/scope.k"
import "k:json_parse"

let NM_PROTOCOL = 1

// Firefox rejects oversized native messages before the host sees them. Keep the
// host's own bound explicit so a malformed length can never drive a large read.
let NM_MAX_MESSAGE = 1048576

func nmEscape(value) {
    let escaped = replace(value, "\\", "\\\\")
    escaped = replace(escaped, "\"", "\\\"")
    escaped = replace(escaped, "\r", "\\r")
    escaped = replace(escaped, "\n", "\\n")
    emit escaped
}

// u32 little-endian helpers. `bufSetDwordAt` is not used because the macOS
// native backend does not expose it consistently; byte writes are portable.
func nmSetU32LE(b, off, value) {
    let v = toInt(value)
    bufSetByte(b, off, v % 256)
    bufSetByte(b, off + 1, v / 256 % 256)
    bufSetByte(b, off + 2, v / 65536 % 256)
    bufSetByte(b, off + 3, v / 16777216 % 256)
}

func nmGetU32LE(b, off) {
    let b0 = toInt(bufGetByte(b, off))
    let b1 = toInt(bufGetByte(b, off + 1))
    let b2 = toInt(bufGetByte(b, off + 2))
    let b3 = toInt(bufGetByte(b, off + 3))
    emit b0 + b1 * 256 + b2 * 65536 + b3 * 16777216
}

func nmFrame(text) {
    let n = len(text)
    if n > NM_MAX_MESSAGE { emit bufNew(0) }
    let out = bufNew(n + 4)
    nmSetU32LE(out, 0, n)
    let i = 0
    while i < n {
        bufSetByte(out, 4 + i, charCode(substring(text, i, i + 1)))
        i += 1
    }
    emit out
}

// Returns "" for a truncated frame, a length that exceeds NM_MAX_MESSAGE, or a
// frame whose 4-byte prefix does not match its body. Native-messaging bodies
// are JSON objects, so an empty body is never a valid message.
func nmUnframe(frame, frameLen) {
    if frameLen < 4 { emit "" }
    let n = nmGetU32LE(frame, 0)
    if n > NM_MAX_MESSAGE { emit "" }
    if frameLen != n + 4 { emit "" }
    let sb = sbNew()
    let i = 0
    while i < n {
        sb = sbAppend(sb, fromCharCode(bufGetByte(frame, 4 + i)))
        i += 1
    }
    emit sbToString(sb)
}

func nmFrameLength(frame) {
    emit nmGetU32LE(frame, 0)
}

func nmRequest(method, requestId, payloadJson) {
    let payload = payloadJson
    if payload == "" { payload = "{}" }
    emit "{\"protocol\":" + (NM_PROTOCOL + "") +
         ",\"method\":\"" + nmEscape(method) +
         "\",\"requestId\":\"" + nmEscape(requestId) +
         "\",\"payload\":" + payload + "}"
}

func nmResponseOk(requestId, resultJson) {
    let result = resultJson
    if result == "" { result = "{}" }
    emit "{\"protocol\":" + (NM_PROTOCOL + "") +
         ",\"requestId\":\"" + nmEscape(requestId) +
         "\",\"ok\":true,\"result\":" + result + "}"
}

func nmResponseError(requestId, code, message) {
    emit "{\"protocol\":" + (NM_PROTOCOL + "") +
         ",\"requestId\":\"" + nmEscape(requestId) +
         "\",\"ok\":false,\"error\":{\"code\":\"" + nmEscape(code) +
         "\",\"message\":\"" + nmEscape(message) + "\"}}"
}

// allowedMethods is a comma-separated list ("host.ping,vault.status") or "*".
// Method names are matched whole, never by prefix, so "vault." cannot widen
// the allowlist.
func nmAllowed(method, allowedMethods) {
    if allowedMethods == "*" { emit 1 }
    if contains("," + allowedMethods + ",", "," + method + ",") { emit 1 }
    emit 0
}

func nmErrorMessage(code) {
    if code == "protocol.version" { emit "Unsupported native-messaging protocol version" }
    if code == "protocol.request_id" { emit "Missing requestId" }
    if code == "protocol.method" { emit "Missing method" }
    if code == "protocol.payload" { emit "payload must be a JSON object" }
    if code == "protocol.unknown_method" { emit "Method is not allowlisted" }
    emit "Invalid native-messaging request"
}

// Validate an already-parsed request map. Returns "ok" or a stable error code.
func nmValidateMap(m, allowedMethods) {
    if jpGet(m, "protocol") != (NM_PROTOCOL + "") { emit "protocol.version" }
    if jpGet(m, "requestId") == "" { emit "protocol.request_id" }
    if jpGet(m, "method") == "" { emit "protocol.method" }
    if jpTypeOf(m, "payload") != "obj" { emit "protocol.payload" }
    if nmAllowed(jpGet(m, "method"), allowedMethods) != 1 {
        emit "protocol.unknown_method"
    }
    emit "ok"
}

func nmValidate(text, allowedMethods) {
    emit nmValidateMap(jpParse(text), allowedMethods)
}

// Every feature request is validated, allowlisted, then scope-gated before
// dispatch. Phase 0 exposes host.ping and host.scope; feature hosts replace the
// final dispatch with their own method registry. A host with an invalid scope
// refuses every method, including host.ping.
func nmHandleScoped(text, allowedMethods, scope) {
    let m = jpParse(text)
    let requestId = jpGet(m, "requestId")
    let status = nmValidateMap(m, allowedMethods)
    if status != "ok" {
        emit nmResponseError(requestId, status, nmErrorMessage(status))
    }
    let method = jpGet(m, "method")
    let scopeStatus = scopeCheckMethod(scope, method)
    if scopeStatus == "context.forbidden" {
        emit nmResponseError(requestId, scopeStatus, scopeForbiddenMessage(scope))
    }
    if scopeStatus != "ok" {
        emit nmResponseError(requestId, scopeStatus, nmErrorMessage(scopeStatus))
    }
    if method == "host.ping" {
        emit nmResponseOk(requestId, "{\"pong\":true,\"protocol\":1}")
    }
    if method == "host.scope" {
        emit nmResponseOk(requestId, scopeJson(scope))
    }
    emit nmResponseError(requestId, "protocol.unknown_method", "Unknown method")
}

func nmBytesEqual(a, aLen, b, bLen) {
    if aLen != bLen { emit 0 }
    let i = 0
    while i < aLen {
        if toInt(bufGetByte(a, i)) != toInt(bufGetByte(b, i)) { emit 0 }
        i += 1
    }
    emit 1
}
