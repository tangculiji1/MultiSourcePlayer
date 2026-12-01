// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.

import Foundation
import JavaScriptCore
import CommonCrypto
import Security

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
// This runtime gives those plugins exactly that surface and nothing else:
// no file system, no `require`, no direct `fetch`, one `__plugin` global.
// It is a separate runtime on purpose — the app's own QuickJS plugin
// contract (search/list/episodes/playUrl on globals) is untouched.
final class IDuanJuRuntime: PluginRuntime {
    let engineName = "i短剧兼容运行时（JavaScriptCore）"

    private var context: JSContext?
    private var pluginId = ""
    private let storageDirectory: URL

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
        self.pluginId = pluginId
        let ctx = JSContext()!
        ctx.exceptionHandler = { _, exception in
            if let exception { print("[iduanju \(pluginId)] JS exception: \(exception)") }
        }
        try installHost(into: ctx)
        ctx.evaluateScript(Self.shim)
        if let exception = ctx.exception { throw PluginError.loadFailed("Shim failed: \(exception)") }

        let transformed = try Self.transform(source: source)
        ctx.evaluateScript(transformed)
        if let exception = ctx.exception {
            throw PluginError.loadFailed("Plugin \(pluginId) failed to load: \(exception)")
        }
        if ctx.objectForKeyedSubscript("__plugin")?.isUndefined != false {
            throw PluginError.loadFailed("Plugin \(pluginId) exports no plugin object")
        }
        context = ctx
    }

    func call<T: Decodable>(_ function: String, arguments: [Any]) async throws -> T {
        let json = try await callJSON(function, arguments: arguments)
        let data = try JSONSerialization.data(withJSONObject: json, options: [.fragmentsAllowed])
        guard data.count <= PluginLimits.maxResponseBytes else {
            throw PluginError.limitExceeded("Plugin response exceeds \(PluginLimits.maxResponseBytes) bytes")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    func callJSON(_ function: String, arguments: [Any]) async throws -> Any {
        guard let ctx = context else {
            throw PluginError.runtimeNotAvailable("Plugin \(pluginId) is not loaded")
        }
        let argsJSON = try Self.jsonText(arguments)
        let name = try Self.jsString(function)
        // JavaScriptCore cannot await from Swift. Drive the call in an
        // async IIFE and publish its outcome into a global slot; polling
        // the slot (while re-evaluating a no-op, which drains JSC's
        // microtask queue) is what settles the call.
        let script = """
            globalThis.__result = null;
            (function () {
                const api = globalThis.__plugin;
                (async () => {
                    try {
                        if (!api) throw new Error("plugin object missing");
                        const fn = api[\(name)];
                        if (typeof fn !== "function") throw new Error("plugin has no method: " + \(name));
                        const out = await fn.apply(api, \(argsJSON));
                        globalThis.__result = { ok: true, json: JSON.stringify(out === undefined ? null : out) };
                    } catch (error) {
                        globalThis.__result = { ok: false, json: String(error && error.message ? error.message : error) };
                    }
                })();
            })();
            0
            """
        ctx.evaluateScript(script)
        if let exception = ctx.exception {
            throw PluginError.loadFailed("Plugin \(pluginId) could not start \(function): \(exception)")
        }
        return try await Self.awaitResultSlot(ctx, pluginId: pluginId, function: function)
    }

    func reset() {
        context = nil
        pluginId = ""
    }

    // MARK: - Source transform

    /// `export default X` is module syntax; evaluate it as a script by
    /// assigning the exported value to `globalThis.__plugin`.
    static func transform(source: String) throws -> String {
        guard let range = source.range(of: "export default", options: .backwards) else {
            throw PluginError.loadFailed("插件没有 export default，不是 i短剧 插件")
        }
        var out = source.replacingCharacters(in: range, with: "globalThis.__plugin =")
        // A trailing `;` after the object is legal; imports are not.
        if out.contains("import ") && out.contains(" from ") {
            throw PluginError.loadFailed("插件含 ESM import，本运行时无法加载")
        }
        return out
    }

    // MARK: - Host surface

    private func installHost(into ctx: JSContext) {
        let host = JSValue(newObjectIn: ctx)!

        // log
        let log: @convention(block) (JSValue?) -> Void = { value in
            let text = value?.toString() ?? "nil"
            print("[iduanju] " + text)
        }
        host.setObject(log, forKeyedSubscript: "log" as NSString)

        // error(code, message) -> Error to be thrown by the plugin
        let error: @convention(block) (JSValue?, JSValue?) -> JSValue? = { code, message in
            guard let current = JSContext.current() else { return nil }
            let text = "\(code?.toString() ?? "E_ERROR"): \(message?.toString() ?? "")"
            return JSValue(newErrorFromMessage: text, in: current)
        }
        host.setObject(error, forKeyedSubscript: "error" as NSString)

        // http.request({url, method, headers, body, timeout})
        let httpObject = JSValue(newObjectIn: ctx)!
        let request: @convention(block) (JSValue?) -> JSValue? = { options in
            let dictionary = options?.toDictionary() as? [String: Any] ?? [:]
            let result = Self.syncRequest(dictionary)
            guard let current = JSContext.current() else { return nil }
            return Self.makeObject(result, in: current)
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
            let text = Self.encode(Self.md5(bytes), as: options["out"] as? String ?? "hex")
            return JSValue(object: text, in: current)
        }
        let sha256: @convention(block) (JSValue?, JSValue?) -> JSValue? = { value, options in
            guard let current = JSContext.current() else { return nil }
            let options = options?.toDictionary() as? [String: Any] ?? [:]
            guard let bytes = Self.bytes(from: value?.toString(), encoding: options["in"] as? String ?? "utf8") else {
                return JSValue(nullIn: current)
            }
            let text = Self.encode(Self.sha256(bytes), as: options["out"] as? String ?? "hex")
            return JSValue(object: text, in: current)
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
        ctx.globalObject.setObject(host, forKeyedSubscript: "__host" as NSString)
    }

    // MARK: - JS helpers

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
        """

    /// Poll `globalThis.__result` until the async IIFE publishes its
    /// outcome. Each round re-evaluates a no-op so JavaScriptCore drains
    /// the microtask queue (that is what actually advances the awaited
    /// work) — a plain property read would never observe it.
    private static func awaitResultSlot(_ ctx: JSContext, pluginId: String, function: String) async throws -> Any {
        let deadline = Date().addingTimeInterval(PluginLimits.callTimeout)
        while Date() < deadline {
            _ = ctx.evaluateScript("0")
            if let slot = ctx.objectForKeyedSubscript("__result"), slot.isObject {
                let ok = slot.forProperty("ok")?.toBool() ?? false
                let text = slot.forProperty("json")?.toString() ?? "null"
                if ok {
                    guard let data = text.data(using: .utf8) else {
                        throw PluginError.invalidResponse("Plugin returned non-UTF8 JSON")
                    }
                    return try JSONSerialization.jsonObject(with: data)
                }
                throw PluginError.callFailed("Plugin \(pluginId) \(function) 失败：\(text)")
            }
            try await Task.sleep(nanoseconds: 40_000_000)
        }
        throw PluginError.callTimedOut("Plugin \(pluginId) \(function) 超过 \(PluginLimits.callTimeout)s 未返回")
    }

    private static func jsonText(_ value: Any) throws -> String {
        if value is [Any] || value is [String: Any] || value is String || value is NSNumber || value is NSNull {
            if let data = try? JSONSerialization.data(withJSONObject: value) {
                return String(decoding: data, as: UTF8.self)
            }
        }
        return "null"
    }

    private static func jsString(_ value: String) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value)
        return String(decoding: data, as: UTF8.self)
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

    /// Build a JS object from a Foundation JSON value.
    private static func makeObject(_ value: Any?, in ctx: JSContext) -> JSValue? {
        guard let value else { return JSValue(nullIn: ctx) }
        if let data = try? JSONSerialization.data(withJSONObject: value),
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
        } else if let value, value is String || value is NSNumber {
            storage[key] = value
        } else {
            storage.removeValue(forKey: key)
        }
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        guard let data = try? JSONSerialization.data(withJSONObject: storage) else { return }
        try? data.write(to: storageURL(plugin: plugin, base: base), options: [.atomic])
    }

    // MARK: - HTTP (synchronous, off the main thread)

    private static func syncRequest(_ options: [String: Any]) -> [String: Any] {
        guard let urlText = options["url"] as? String, let url = URL(string: urlText) else {
            return ["status": 0, "body": "", "headers": [String: String](), "error": "invalid url"]
        }
        var request = URLRequest(url: url)
        request.httpMethod = ((options["method"] as? String) ?? "GET").uppercased()
        request.timeoutInterval = (options["timeout"] as? Double) ?? 20
        if let headers = options["headers"] as? [String: Any] {
            for (key, value) in headers {
                request.setValue("\(value)", forHTTPHeaderField: key)
            }
        }
        if let body = options["body"] {
            if let text = body as? String {
                request.httpBody = text.data(using: .utf8)
            } else if let data = try? JSONSerialization.data(withJSONObject: body) {
                request.httpBody = data
            }
        }

        var status = 0
        var text = ""
        var responseHeaders: [String: String] = [:]
        let semaphore = DispatchSemaphore(value: 0)
        let task = URLSession.shared.dataTask(with: request) { data, response, _ in
            if let http = response as? HTTPURLResponse {
                status = http.statusCode
                for (key, value) in http.allHeaderFields {
                    responseHeaders[String(describing: key).lowercased()] = String(describing: value)
                }
            }
            if let data { text = String(decoding: data, as: UTF8.self) }
            semaphore.signal()
        }
        task.resume()
        _ = semaphore.wait(timeout: .now() + max(5, (options["timeout"] as? Double) ?? 20) + 2)
        return ["status": status, "body": text, "headers": responseHeaders]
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
            if let base = buffer.baseAddress {
                CC_MD5(base, CC_LONG(bytes.count), &digest)
            }
        }
        return digest
    }

    static func sha256(_ bytes: [UInt8]) -> [UInt8] {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        bytes.withUnsafeBytes { buffer in
            if let base = buffer.baseAddress {
                CC_SHA256(base, CC_LONG(bytes.count), &digest)
            }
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
                    // kCCOption* come in as Int in the iOS SDK; build the
                    // flag mask as Int, then hand CCCrypt its CCOptions.
                    let mask = (padding ? kCCOptionPKCS7Padding : 0) | (cbc ? 0 : kCCOptionECBMode)
                    let flags = CCOptions(mask)
                    status = CCCrypt(
                        CCOperation(encrypt ? kCCEncrypt : kCCDecrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        flags,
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
        let result = Array(out.prefix(moved))
        return encode(result, as: options["out"] as? String ?? "hex")
    }
}
