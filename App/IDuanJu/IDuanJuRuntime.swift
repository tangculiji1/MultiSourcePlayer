// SPDX-License-Identifier: GPL-3.0-only
// GRAFT NOTE (v2): adapted from MultiSourcePlayer (GPL-3.0-only). See /tmp/v2-graft/PLACEMENT.md
// for the adaptation list. Do not edit the original in place; this copy lives in the v2 tree.
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.

import Foundation
import JavaScriptCore
import CommonCrypto

// MARK: - i短剧 (iDuanJu) script runtime
//
// iDuanJu plugins are ES modules that export a plugin object:
//
//     export default { home, category, search, suggestions, detail, play, … }
//
// and reach the network, storage and crypto through a host object:
//
//     host.http.request({ url, method, headers, body, timeout })
//     host.storage.get(key) / host.storage.set(key, value)
//     host.log(text)
//     host.crypto.md5(value, { in, out }) / host.crypto.sha256(…)
//     host.crypto.aes({ op, mode, padding, key, keyEncoding, iv, data, in, out })
//     host.crypto.randomHex(n)
//     host.codec.convert(value, from, to)
//
// Threading rules (the reason this file is shaped the way it is):
//  - One JavaScriptCore context, owned by one private serial queue. Every
//    evaluate happens on that queue; JSValue never crosses threads.
//  - `host.http.request` returns a real Promise. The HTTP work runs on a
//    URLSession task, and the resolve/reject runs back on the JS queue
//    through the `__hostResolve(id, ok, payload)` shim — never by carrying
//    a JSValue between threads, and never by blocking the caller.
//  - Swift waits for a call by polling its own JS-side result slot on
//    the JS queue, re-evaluating `0` each round so the microtask queue
//    drains. The slot is unique per call: several calls may run at once
//    (the short-drama feed resolves a few episodes in parallel), and a
//    shared slot let one call steal another call's answer — the wrong
//    stream URL, or a failure that belonged to a different episode.
//    A blocked HTTP call can no longer stall the main thread, which is what
//    made the app look like it had crashed.
/// `context` and `pluginId` are only ever touched on `jsQueue` (every
/// access goes through `jsQueue.sync` / `jsQueue.async`), `storageDirectory`
/// is a `let`, and the response cache is `NSLock`-guarded — so the runtime
/// is safe to share across the `@Sendable` closures that hop onto the JS
/// queue, even though `JSContext` itself is not `Sendable`. This is the
/// same `@unchecked Sendable` approach the codebase already uses for
/// `UncheckedJSValue` / `UncheckedPluginCall` in PluginRuntime.swift.
final class IDuanJuRuntime: PluginRuntime, @unchecked Sendable {
    let engineName = "i短剧兼容运行时（JavaScriptCore）"

    /// The only queue that touches `context` and every JSValue.
    private let jsQueue = DispatchQueue(label: "msp.iduanju.js", qos: .userInitiated)
    private var context: JSContext?
    private var pluginId = ""
    private let storageDirectory: URL
    private let cache = HTTPResponseCache()

    init(storageDirectory: URL? = nil) {
        if let storageDirectory {
            self.storageDirectory = storageDirectory
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.storageDirectory = base.appendingPathComponent("IDuanJuRuntime", isDirectory: true)
        }
    }

    // MARK: - PluginRuntime

    func load(source: String, pluginId: String) async throws {
        guard source.utf8.count <= PluginLimits.maxSourceBytes else {
            throw PluginError.limitExceeded("Plugin source exceeds \(PluginLimits.maxSourceBytes) bytes")
        }
        let transformed = try Self.transform(source: source)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            jsQueue.async {
                do {
                    let ctx = JSContext()!
                    ctx.exceptionHandler = { _, exception in
                        if let exception { print("[iduanju \(pluginId)] JS exception: \(exception)") }
                    }
                    self.context = ctx
                    self.pluginId = pluginId
                    self.installHost(into: ctx)
                    ctx.evaluateScript(Self.shim)
                    if let exception = ctx.exception {
                        throw PluginError.loadFailed("Shim failed: \(exception)")
                    }
                    ctx.evaluateScript(transformed)
                    if let exception = ctx.exception {
                        throw PluginError.loadFailed("Plugin \(pluginId) failed to load: \(exception)")
                    }
                    if ctx.objectForKeyedSubscript("__plugin")?.isUndefined != false {
                        throw PluginError.loadFailed("Plugin \(pluginId) exports no plugin object")
                    }
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func call<T: Decodable>(_ function: String, arguments: [Any]) async throws -> T {
        let json = try await callJSON(function, arguments: arguments).value
        let data = try JSONSafety.jsonData(from: json, options: [.fragmentsAllowed])
        guard data.count <= PluginLimits.maxResponseBytes else {
            throw PluginError.limitExceeded("Plugin response exceeds \(PluginLimits.maxResponseBytes) bytes")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    func callJSON(_ function: String, arguments: [Any]) async throws -> SendableJSONValue {
        let argsJSON = try Self.jsonText(arguments)
        let name = try Self.jsString(function)
        // One result slot per call: the feed resolves several episodes
        // at once (see ShortDramaFeedView.resolveStreams), and a shared
        // `__result` let one call steal another's answer — the wrong
        // stream URL, or a failure that belonged to a different episode.
        let slot = "__result_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let startScript = """
            globalThis.\(slot) = null;
            (function () {
                const api = globalThis.__plugin;
                (async () => {
                    try {
                        if (!api) throw new Error("plugin object missing");
                        const fn = api[\(name)];
                        if (typeof fn !== "function") throw new Error("plugin has no method: " + \(name));
                        const out = await fn.apply(api, \(argsJSON));
                        globalThis.\(slot) = { ok: true, json: JSON.stringify(out === undefined ? null : out) };
                    } catch (error) {
                        globalThis.\(slot) = { ok: false, json: String(error && error.message ? error.message : error) };
                    }
                })();
            })();
            0
            """
        try jsQueue.sync {
            guard let ctx = context else {
                throw PluginError.runtimeNotAvailable("Plugin \(pluginId) is not loaded")
            }
            ctx.evaluateScript(startScript)
            if let exception = ctx.exception {
                throw PluginError.loadFailed("Plugin \(pluginId) could not start \(function): \(exception)")
            }
        }
        return SendableJSONValue(value: try await pollResult(function: function, slot: slot))
    }

    func reset() {
        jsQueue.sync {
            context = nil
            pluginId = ""
        }
    }

    // MARK: - Result polling (never on the JS queue's caller thread)

    private func pollResult(function: String, slot: String) async throws -> Any {
        let deadline = Date().addingTimeInterval(PluginLimits.callTimeout)
        while Date() < deadline {
            let snapshot: (ok: Bool, json: String)? = jsQueue.sync {
                guard let ctx = context else { return nil }
                // Re-evaluating drains JavaScriptCore's microtask queue,
                // which is what advances the awaited plugin work.
                _ = ctx.evaluateScript("0")
                guard let value = ctx.objectForKeyedSubscript(slot), value.isObject else { return nil }
                let ok = value.forProperty("ok")?.toBool() ?? false
                let json = value.forProperty("json")?.toString() ?? "null"
                // Drop this call's slot once read, so a later call can
                // never pick up a stale answer.
                ctx.evaluateScript("delete globalThis.\(slot)")
                return (ok, json)
            }
            if let snapshot {
                if snapshot.ok {
                    guard let data = snapshot.json.data(using: .utf8) else {
                        throw PluginError.invalidResponse("Plugin returned non-UTF8 JSON")
                    }
                    return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
                }
                throw PluginError.callFailed("插件 \(function) 返回错误：\(snapshot.json)")
            }
            try await Task.sleep(nanoseconds: 12_000_000)
        }
        // The call never answered; drop its slot so the late answer
        // (if it ever lands) is never read by another call.
        jsQueue.async { [weak self] in
            guard let ctx = self?.context else { return }
            ctx.evaluateScript("delete globalThis.\(slot)")
        }
        throw PluginError.callTimedOut("插件 \(function) 超过 \(PluginLimits.callTimeout)s 未返回")
    }

    // MARK: - Source transform

    /// `export default X` is module syntax; evaluate it as a script by
    /// assigning the exported value to `globalThis.__plugin`.
    static func transform(source: String) throws -> String {
        guard let range = source.range(of: "export default", options: .backwards) else {
            throw PluginError.loadFailed("插件没有 export default，不是 i短剧 插件")
        }
        let out = source.replacingCharacters(in: range, with: "globalThis.__plugin =")
        if out.contains("import ") && out.contains(" from ") {
            throw PluginError.loadFailed("插件含 ESM import，本运行时无法加载")
        }
        return out
    }

    // MARK: - JS shim

    /// Async HTTP wrapper: JS asks, the host answers later via
    /// `__hostResolve`. No JSValue is ever handed across threads.
    private static let shim = """
        var console = {
          log: function () { host.log(Array.prototype.join.call(arguments, ' ')); },
          warn: function () { host.log(Array.prototype.join.call(arguments, ' ')); },
          error: function () { host.log(Array.prototype.join.call(arguments, ' ')); }
        };
        if (typeof globalThis.setTimeout !== 'function') {
          globalThis.setTimeout = function (fn) { if (typeof fn === 'function') fn(); return 0; };
          globalThis.clearTimeout = function () {};
        }
        if (typeof globalThis.atob !== 'function') {
          globalThis.atob = function (s) { return host.codec.convert(String(s), 'base64', 'utf8'); };
          globalThis.btoa = function (s) { return host.codec.convert(String(s), 'utf8', 'base64'); };
        }
        var __pending = Object.create(null);
        var __seq = 0;
        function __nextRequestId() { __seq += 1; return __seq; }
        function __hostResolve(id, ok, payload) {
          var entry = __pending[id];
          if (!entry) return;
          delete __pending[id];
          if (ok) {
            try { entry.resolve(JSON.parse(payload)); }
            catch (error) { entry.reject(new Error('bad host payload: ' + error)); }
          } else {
            entry.reject(new Error(payload));
          }
        }
        function __httpRequest(options) {
          return new Promise(function (resolve, reject) {
            var id = __nextRequestId();
            __pending[id] = { resolve: resolve, reject: reject };
            try {
              __hostHttpStart(id, JSON.stringify(options || {}));
            } catch (error) {
              delete __pending[id];
              reject(error);
            }
          });
        }
        """

    // MARK: - Host surface

    private func installHost(into ctx: JSContext) {
        let host = JSValue(newObjectIn: ctx)!

        let log: @convention(block) (JSValue?) -> Void = { value in
            let text = value?.toString() ?? "nil"
            print("[iduanju] " + text)
        }
        host.setObject(log, forKeyedSubscript: "log" as NSString)

        let error: @convention(block) (JSValue?, JSValue?) -> JSValue? = { code, message in
            guard let current = JSContext.current() else { return nil }
            let text = "\(code?.toString() ?? "E_ERROR"): \(message?.toString() ?? "")"
            return JSValue(newErrorFromMessage: text, in: current)
        }
        host.setObject(error, forKeyedSubscript: "error" as NSString)

        // http.request -> Promise, resolved through __hostResolve.
        let httpObject = JSValue(newObjectIn: ctx)!
        let startRequest: @convention(block) (JSValue?, JSValue?) -> Void = { id, json in
            guard let id = id?.toInt32(),
                  let text = json?.toString(),
                  let data = text.data(using: .utf8),
                  let options = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                return
            }
            let requestId = Int(id)
            Task { [weak self] in
                guard let self else { return }
                let result = await self.send(options)
                let payload = (try? Self.jsonText(result)) ?? #"{"status":0,"body":"","headers":{}}"#
                let literal = (try? Self.jsString(payload)) ?? "\"\""
                self.jsQueue.async {
                    guard let ctx = self.context else { return }
                    ctx.evaluateScript("__hostResolve(\(requestId), true, \(literal))")
                }
            }
        }
        ctx.globalObject.setObject(startRequest, forKeyedSubscript: "__hostHttpStart" as NSString)

        let request: @convention(block) (JSValue?) -> JSValue? = { options in
            guard let current = JSContext.current(),
                  let wrapper = current.globalObject.forProperty("__httpRequest") else { return nil }
            return wrapper.call(withArguments: [options ?? JSValue(undefinedIn: current)])
        }
        httpObject.setObject(request, forKeyedSubscript: "request" as NSString)
        host.setObject(httpObject, forKeyedSubscript: "http" as NSString)

        // storage.get / set / remove
        let storageObject = JSValue(newObjectIn: ctx)!
        let storageGet: @convention(block) (JSValue?) -> JSValue? = { key in
            guard let current = JSContext.current() else { return nil }
            guard let key = key?.toString(),
                  let object = Self.storageValue(plugin: self.pluginId, key: key, base: self.storageDirectory) else {
                return JSValue(nullIn: current)
            }
            return Self.makeObject(object, in: current)
        }
        let storageSet: @convention(block) (JSValue?, JSValue?) -> Void = { key, value in
            guard let key = key?.toString() else { return }
            let object: Any?
            if let value, value.isObject {
                object = Self.foundation(from: value)
            } else if let value, !value.isUndefined, !value.isNull {
                object = value.toObject()
            } else {
                object = nil
            }
            Self.setStorageValue(plugin: self.pluginId, key: key, value: object, base: self.storageDirectory)
        }
        let storageRemove: @convention(block) (JSValue?) -> Void = { key in
            guard let key = key?.toString() else { return }
            Self.setStorageValue(plugin: self.pluginId, key: key, value: nil, base: self.storageDirectory)
        }
        storageObject.setObject(storageGet, forKeyedSubscript: "get" as NSString)
        storageObject.setObject(storageSet, forKeyedSubscript: "set" as NSString)
        storageObject.setObject(storageRemove, forKeyedSubscript: "remove" as NSString)
        host.setObject(storageObject, forKeyedSubscript: "storage" as NSString)

        // crypto.md5 / sha256 / aes / randomHex
        let cryptoObject = JSValue(newObjectIn: ctx)!
        let md5: @convention(block) (JSValue?, JSValue?) -> JSValue? = { value, options in
            guard let current = JSContext.current() else { return nil }
            let options = options?.toDictionary() as? [String: Any] ?? [:]
            guard let bytes = Self.bytes(from: value?.toString(), encoding: options["in"] as? String ?? "utf8") else {
                return JSValue(nullIn: current)
            }
            return JSValue(object: Self.encode(Self.md5(bytes), as: options["out"] as? String ?? "hex"), in: current)
        }
        let sha256: @convention(block) (JSValue?, JSValue?) -> JSValue? = { value, options in
            guard let current = JSContext.current() else { return nil }
            let options = options?.toDictionary() as? [String: Any] ?? [:]
            guard let bytes = Self.bytes(from: value?.toString(), encoding: options["in"] as? String ?? "utf8") else {
                return JSValue(nullIn: current)
            }
            return JSValue(object: Self.encode(Self.sha256(bytes), as: options["out"] as? String ?? "hex"), in: current)
        }
        let aes: @convention(block) (JSValue?) -> JSValue? = { options in
            guard let current = JSContext.current() else { return nil }
            guard let dictionary = options?.toDictionary() as? [String: Any],
                  let result = Self.aes(dictionary) else {
                return JSValue(newErrorFromMessage: "aes 参数不完整或加密失败", in: current)
            }
            return JSValue(object: result, in: current)
        }
        let randomHex: @convention(block) (JSValue?) -> JSValue? = { count in
            guard let current = JSContext.current() else { return nil }
            let n = max(1, Int(count?.toInt32() ?? 16))
            var bytes = [UInt8](repeating: 0, count: n)
            for index in bytes.indices { bytes[index] = UInt8.random(in: 0...255) }
            return JSValue(object: bytes.map { String(format: "%02x", $0) }.joined(), in: current)
        }
        cryptoObject.setObject(md5, forKeyedSubscript: "md5" as NSString)
        cryptoObject.setObject(sha256, forKeyedSubscript: "sha256" as NSString)
        cryptoObject.setObject(aes, forKeyedSubscript: "aes" as NSString)
        cryptoObject.setObject(randomHex, forKeyedSubscript: "randomHex" as NSString)
        host.setObject(cryptoObject, forKeyedSubscript: "crypto" as NSString)

        // codec.convert(value, from, to)
        let codecObject = JSValue(newObjectIn: ctx)!
        let convert: @convention(block) (JSValue?, JSValue?, JSValue?) -> JSValue? = { value, from, to in
            guard let current = JSContext.current() else { return nil }
            guard let bytes = Self.bytes(from: value?.toString(), encoding: from?.toString() ?? "utf8") else {
                return JSValue(nullIn: current)
            }
            return JSValue(object: Self.encode(bytes, as: to?.toString() ?? "utf8"), in: current)
        }
        codecObject.setObject(convert, forKeyedSubscript: "convert" as NSString)
        host.setObject(codecObject, forKeyedSubscript: "codec" as NSString)

        ctx.globalObject.setObject(host, forKeyedSubscript: "host" as NSString)
    }

    // MARK: - HTTP

    /// One request, off the JS queue. Cached briefly so a grid refresh
    /// does not hammer the same endpoint.
    private func send(_ options: [String: Any]) async -> [String: Any] {
        guard let urlText = options["url"] as? String, let url = URL(string: urlText) else {
            return ["status": 0, "body": "", "headers": [String: String](), "error": "invalid url"]
        }
        let method = ((options["method"] as? String) ?? "GET").uppercased()
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = min(max((options["timeout"] as? Double) ?? 20, 5), 45)
        if let headers = options["headers"] as? [String: Any] {
            for (key, value) in headers { request.setValue("\(value)", forHTTPHeaderField: key) }
        }
        if let body = options["body"] {
            if let text = body as? String {
                request.httpBody = text.data(using: .utf8)
            } else if let data = try? JSONSafety.jsonData(from: body) {
                // Sanitized first: a body carrying NaN/Infinity (or any
                // non-JSON value) used to raise an NSException here that
                // Swift try? cannot catch, aborting the app.
                request.httpBody = data
            }
        }
        let key = "\(method) \(url.absoluteString) \(request.httpBody?.count ?? 0)"
        if let cached = cache.value(for: key) { return cached }

        var status = 0
        var text = ""
        var responseHeaders: [String: String] = [:]
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse {
                status = http.statusCode
                for (key, value) in http.allHeaderFields {
                    responseHeaders[String(describing: key).lowercased()] = String(describing: value)
                }
            }
            text = String(decoding: data, as: UTF8.self)
        } catch {
            return ["status": 0, "body": "", "headers": [String: String](), "error": error.localizedDescription]
        }
        let result: [String: Any] = ["status": status, "body": text, "headers": responseHeaders]
        if method == "GET", status == 200 {
            cache.store(result, for: key)
        }
        return result
    }

    // MARK: - JS helpers

    private static func jsonText(_ value: Any) throws -> String {
        if let data = try? JSONSafety.jsonData(from: value, options: [.fragmentsAllowed]) {
            return String(decoding: data, as: UTF8.self)
        }
        return "null"
    }

    /// Encode one string as a JSON string literal (e.g. `"home"`).
    /// A bare String is a top-level fragment: serializing it WITHOUT
    /// `.fragmentsAllowed` raises an NSException ("Invalid top-level
    /// type in JSON write") that Swift `try` cannot catch — this was
    /// the short-drama crash (every i短剧 call runs through here
    /// first, in `callJSON`). With `.fragmentsAllowed` it encodes fine.
    private static func jsString(_ value: String) throws -> String {
        try JSONSafety.jsonText(from: value, options: [.fragmentsAllowed])
    }

    /// Turn any JS value into a Foundation JSON value (string, array, dict).
    private static func foundation(from value: JSValue?) -> Any? {
        guard let value, !value.isUndefined else { return nil }
        if value.isNull { return NSNull() }
        guard value.isObject else { return value.toObject() }
        guard let context = value.context,
              let json = context.objectForKeyedSubscript("JSON")?
                  .invokeMethod("stringify", withArguments: [value])?.toString(),
              let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return object
    }

    private static func makeObject(_ value: Any?, in ctx: JSContext) -> JSValue? {
        guard let value else { return JSValue(nullIn: ctx) }
        if let data = try? JSONSafety.jsonData(from: value, options: [.fragmentsAllowed]),
           let text = String(data: data, encoding: .utf8) {
            return ctx.evaluateScript("(\(text))")
        }
        if let text = value as? String {
            return JSValue(object: text, in: ctx)
        }
        return JSValue(object: value, in: ctx)
    }

    // MARK: - Storage

    private static func storageURL(plugin: String, base: URL) -> URL {
        base.appendingPathComponent(plugin.replacingOccurrences(of: "/", with: "_") + ".json")
    }

    private static func loadStorage(plugin: String, base: URL) -> [String: Any] {
        guard let data = try? Data(contentsOf: storageURL(plugin: plugin, base: base)),
              let raw = try? JSONSerialization.jsonObject(with: data),
              let object = raw as? [String: Any] else { return [:] }
        return object
    }

    private static func storageValue(plugin: String, key: String, base: URL) -> Any? {
        loadStorage(plugin: plugin, base: base)[key]
    }

    private static func setStorageValue(plugin: String, key: String, value: Any?, base: URL) {
        var storage = loadStorage(plugin: plugin, base: base)
        if let value, JSONSerialization.isValidJSONObject(value) {
            storage[key] = value
        } else if let number = value as? NSNumber, number.doubleValue.isFinite {
            // A bare number (e.g. a count a plugin stored). NaN/±Infinity
            // would raise inside data(withJSONObject:) below, so they are
            // dropped instead of stored.
            storage[key] = number
        } else if value is String {
            storage[key] = value
        } else {
            storage.removeValue(forKey: key)
        }
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        guard let data = try? JSONSafety.jsonData(from: storage) else { return }
        try? data.write(to: storageURL(plugin: plugin, base: base), options: [.atomic])
    }

    // MARK: - Crypto / codec primitives

    static func bytes(from text: String?, encoding: String) -> [UInt8]? {
        guard let text else { return nil }
        switch encoding.lowercased() {
        case "hex":
            return hexBytes(text)
        case "base64":
            return [UInt8](Data(base64Encoded: text) ?? Data())
        default:
            return Array(text.utf8)
        }
    }

    static func hexBytes(_ text: String) -> [UInt8]? {
        let clean = text.filter { $0.isHexDigit }
        guard clean.count % 2 == 0 else { return nil }
        var out = [UInt8]()
        var index = clean.startIndex
        while index < clean.endIndex {
            let next = clean.index(index, offsetBy: 2)
            guard let byte = UInt8(clean[index..<next], radix: 16) else { return nil }
            out.append(byte)
            index = next
        }
        return out
    }

    static func encode(_ bytes: [UInt8], as encoding: String) -> String {
        switch encoding.lowercased() {
        case "hex":
            return bytes.map { String(format: "%02x", $0) }.joined()
        case "base64":
            return Data(bytes).base64EncodedString()
        default:
            return String(decoding: bytes, as: UTF8.self)
        }
    }

    static func md5(_ bytes: [UInt8]) -> [UInt8] {
        var digest = [UInt8](repeating: 0, count: Int(CC_MD5_DIGEST_LENGTH))
        bytes.withUnsafeBytes { buffer in
            if let base = buffer.baseAddress { CC_MD5(base, CC_LONG(bytes.count), &digest) }
        }
        return digest
    }

    static func sha256(_ bytes: [UInt8]) -> [UInt8] {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        bytes.withUnsafeBytes { buffer in
            if let base = buffer.baseAddress { CC_SHA256(base, CC_LONG(bytes.count), &digest) }
        }
        return digest
    }

    /// AES with the option object iDuanJu plugins pass:
    /// `{op, mode, padding, key, keyEncoding, iv, ivEncoding, data, in, out}`.
    static func aes(_ options: [String: Any]) -> String? {
        guard let keyText = options["key"] as? String,
              let dataText = options["data"] as? String,
              let key = bytes(from: keyText, encoding: options["keyEncoding"] as? String ?? "hex"),
              let input = bytes(from: dataText, encoding: options["in"] as? String ?? "hex") else { return nil }
        let iv = bytes(from: options["iv"] as? String, encoding: options["ivEncoding"] as? String ?? "hex") ?? []
        let encrypt = ((options["op"] as? String) ?? "encrypt").lowercased() != "decrypt"
        let cbc = ((options["mode"] as? String) ?? "cbc").lowercased() == "cbc"
        let padding = ((options["padding"] as? String) ?? "pkcs7").lowercased() == "pkcs7"

        var out = [UInt8](repeating: 0, count: input.count + kCCBlockSizeAES128)
        var moved = 0
        var status = CCCryptorStatus(kCCParamError)
        key.withUnsafeBytes { keyBuffer in
            input.withUnsafeBytes { inputBuffer in
                let call: (UnsafeRawPointer?) -> Void = { ivPointer in
                    let mask = (padding ? kCCOptionPKCS7Padding : 0) | (cbc ? 0 : kCCOptionECBMode)
                    status = CCCrypt(
                        CCOperation(encrypt ? kCCEncrypt : kCCDecrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(mask),
                        keyBuffer.baseAddress, key.count,
                        ivPointer,
                        inputBuffer.baseAddress, input.count,
                        &out, out.count,
                        &moved
                    )
                }
                if cbc {
                    iv.withUnsafeBytes { ivBuffer in call(ivBuffer.baseAddress) }
                } else {
                    call(nil)
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return encode(Array(out.prefix(moved)), as: options["out"] as? String ?? "hex")
    }
}

// MARK: - Tiny response cache

/// Short-lived cache for plugin GETs, so one grid refresh does not fire
/// the same request a dozen times. Bounded and locked; never blocks.
private final class HTTPResponseCache {
    private var storage: [String: (value: [String: Any], at: Date)] = [:]
    private let lock = NSLock()
    private let ttl: TimeInterval = 90
    private let limit = 64

    func value(for key: String) -> [String: Any]? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = storage[key] else { return nil }
        if Date().timeIntervalSince(entry.at) > ttl {
            storage.removeValue(forKey: key)
            return nil
        }
        return entry.value
    }

    func store(_ value: [String: Any], for key: String) {
        lock.lock()
        defer { lock.unlock() }
        if storage.count >= limit {
            let oldest = storage.min { $0.value.at < $1.value.at }
            if let oldest { storage.removeValue(forKey: oldest.key) }
        }
        storage[key] = (value, Date())
    }
}
