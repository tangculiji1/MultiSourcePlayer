// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.

import Foundation
import JavaScriptCore
import CommonCrypto
import Compression

// MARK: - TVBox JS spider runtime
//
// Runs a TVBox type-3 spider (a remote `.js` ESM bundle such as the
// ones 映匣's tvbox.json points at) on JavaScriptCore, so the four JS
// sites — Bilibili, Hongguo, Xifan, Hema — can list, search, detail
// and play without a MacCMS endpoint.
//
// Why JavaScriptCore and not the QuickJS bridge: the spiders need a
// *synchronous* host `req` (they call it like a blocking function and
// keep going), host globals (`Buffer`, `pako`, `nativeCrypto`,
// `CryptoJS`, `local`, `__cheerio`), and calls that run 8–20 s —
// QuickJS has no host-function bridge and a 5 s interrupt budget.
//
// One instance serves one site config (`TVBoxConfig`, kind `.js`).
// The remote spider source is fetched on demand from the config's
// own `api` URL and cached under Application Support/TVBoxSpiders/
// (named by the SHA-256 of the API URL); no spider source is ever
// bundled into the repo, and nothing is fetched from any other URL
// except the optional cheerio fallback (see `ensureCheerio`).
//
// Threading mirrors `IDuanJuRuntime`: one JSContext owned by one
// private serial queue; every evaluation happens there; Swift waits
// for a call by polling a *unique per-call* result slot so parallel
// calls can never steal each other's answer. Spider return values
// go through `JSON.stringify` in JS and `JSONSafety.sanitized`
// here — `JSONSerialization.data(withJSONObject:)` is never called
// on an unvalidated object graph (that uncatchable NSException is
// what crashed the short-drama tab; see PluginRuntime.swift).
final class TVBoxSpiderRuntime {
    let config: TVBoxConfig

    /// The only queue that touches `context` and every JSValue.
    private let jsQueue = DispatchQueue(label: "msp.tvboxspider.js", qos: .userInitiated)
    private var context: JSContext?
    private var loaded = false
    private var hadCheerioImport = false
    private var cheerioAttempted = false

    private let cacheDirectory: URL
    private let spiderCacheFile: URL
    private let cheerioCacheFile: URL
    private let localPrefix: String
    private let session: URLSession
    private let sessionDelegate = SpiderSessionDelegate()
    private let cookieStore = SpiderCookieStore()

    init(config: TVBoxConfig) {
        self.config = config
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("TVBoxSpiders", isDirectory: true)
        self.cacheDirectory = base
        let digest = IDuanJuRuntime.encode(IDuanJuRuntime.sha256(Array(config.apiURL.absoluteString.utf8)), as: "hex")
        self.spiderCacheFile = base.appendingPathComponent(digest + ".js")
        self.cheerioCacheFile = base.appendingPathComponent("cheerio.min.js")
        self.localPrefix = "TVBoxSpider." + config.id + "."
        let configuration = URLSessionConfiguration.default
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        self.session = URLSession(configuration: configuration, delegate: sessionDelegate, delegateQueue: nil)
    }

    // MARK: - Load

    /// Fetch (or reuse the cached copy of) the spider source, transform
    /// the ESM bundle into a classic script, install the host API and
    /// evaluate it. Calls the spider's optional `init(ext)` afterwards
    /// with the config's `ext` string.
    func load() async throws {
        if loaded { return }
        let source = try await fetchSpiderSource()
        let transformed = try Self.transform(source: source)
        hadCheerioImport = transformed.hadCheerioImport
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            jsQueue.async {
                do {
                    let ctx = JSContext()!
                    ctx.exceptionHandler = { _, exception in
                        if let exception { print("[tvbox-spider \(self.config.name)] JS exception: \(exception)") }
                    }
                    self.context = ctx
                    self.installHost(into: ctx)
                    ctx.evaluateScript(Self.shim)
                    if let exception = ctx.exception {
                        throw PluginError.loadFailed("Spider shim failed: \(exception)")
                    }
                    ctx.evaluateScript(transformed.script)
                    if let exception = ctx.exception {
                        throw PluginError.loadFailed("Spider \(self.config.name) failed to load: \(exception)")
                    }
                    if ctx.objectForKeyedSubscript("__spider")?.isUndefined != false {
                        throw PluginError.loadFailed("Spider \(self.config.name) exports no default object")
                    }
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
        loaded = true
        // `init` is optional and synchronous in all four known spiders;
        // a missing one is fine, a failing one is not fatal either.
        _ = try? await callJSON("init", arguments: [config.ext ?? "{}"])
    }

    func reset() {
        jsQueue.sync {
            context = nil
            loaded = false
        }
    }

    // MARK: - Calls

    /// Call a spider method (`home`, `homeVod`, `category`, `detail`,
    /// `search`, `play`, …). The method may be sync or async; its
    /// return value comes back as a sanitized Foundation JSON value.
    /// One call may run up to 60 s — spider `play` chains several
    /// requests (Hongguo: device registration, then the app API, then
    /// the web fallback).
    func callJSON(_ function: String, arguments: [Any]) async throws -> Any {
        if function == "category" { await ensureCheerioIfNeeded() }
        let argsJSON: String
        do {
            argsJSON = String(decoding: try JSONSafety.jsonData(from: arguments), as: UTF8.self)
        } catch {
            throw PluginError.badJSON("Spider arguments could not be encoded: \(error.localizedDescription)")
        }
        let nameLiteral: String
        do {
            nameLiteral = String(decoding: try JSONSafety.jsonData(from: function, options: [.fragmentsAllowed]), as: UTF8.self)
        } catch {
            throw PluginError.badJSON("Spider function name could not be encoded")
        }
        let slot = "__result_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let startScript = """
            globalThis.\(slot) = null;
            (function () {
                const api = globalThis.__spider;
                (async () => {
                    try {
                        if (!api) throw new Error("spider object missing");
                        const fn = api[\(nameLiteral)];
                        if (typeof fn !== "function") throw new Error("spider has no method: " + \(nameLiteral));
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
                throw PluginError.runtimeNotAvailable("Spider \(config.name) is not loaded")
            }
            ctx.evaluateScript(startScript)
            if let exception = ctx.exception {
                throw PluginError.loadFailed("Spider \(config.name) could not start \(function): \(exception)")
            }
        }
        return try await pollResult(function: function, slot: slot)
    }

    private func pollResult(function: String, slot: String) async throws -> Any {
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            let snapshot: (ok: Bool, json: String)? = jsQueue.sync {
                guard let ctx = context else { return nil }
                _ = ctx.evaluateScript("0")
                guard let value = ctx.objectForKeyedSubscript(slot), value.isObject else { return nil }
                let ok = value.forProperty("ok")?.toBool() ?? false
                let json = value.forProperty("json")?.toString() ?? "null"
                ctx.evaluateScript("delete globalThis.\(slot)")
                return (ok, json)
            }
            if let snapshot {
                if snapshot.ok {
                    guard snapshot.json.utf8.count <= PluginLimits.maxResponseBytes else {
                        throw PluginError.limitExceeded("Spider response exceeds \(PluginLimits.maxResponseBytes) bytes")
                    }
                    guard let data = snapshot.json.data(using: .utf8),
                          let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
                        throw PluginError.invalidResponse("Spider returned unparseable JSON")
                    }
                    // JSON.stringify already turns non-finite numbers into
                    // null; sanitize again so nothing unserializable can
                    // reach a later data(withJSONObject:) downstream.
                    return JSONSafety.sanitized(object) ?? NSNull()
                }
                throw PluginError.callFailed("Spider \(function) 返回错误：\(snapshot.json)")
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        jsQueue.async { [weak self] in
            guard let ctx = self?.context else { return }
            ctx.evaluateScript("delete globalThis.\(slot)")
        }
        throw PluginError.callTimedOut("Spider \(function) 超过 60s 未返回")
    }

    // MARK: - Spider source fetch + ESM transform

    private func fetchSpiderSource() async throws -> String {
        var request = URLRequest(url: config.apiURL, timeoutInterval: 20)
        request.setValue(TVBoxCMSClient.userAgent, forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode),
                  !data.isEmpty, data.count <= PluginLimits.maxSourceBytes else {
                throw PluginError.loadFailed("Spider source fetch failed")
            }
            let text = String(decoding: data, as: UTF8.self)
            try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            try? text.write(to: spiderCacheFile, atomically: true, encoding: .utf8)
            return text
        } catch {
            if let cached = try? String(contentsOf: spiderCacheFile, encoding: .utf8), !cached.isEmpty {
                return cached
            }
            throw PluginError.loadFailed("Spider \(config.name) 拉取失败且无缓存：\(error.localizedDescription)")
        }
    }

    /// Mirror of /tmp/spider-test/transform.js: drop ESM `import` lines
    /// (cheerio is provided by the host as `globalThis.__cheerio`, so
    /// the spider's bare `cheerio` name is rebound to it) and replace
    /// the trailing `export { …, <name> as default, … };` with
    /// `globalThis.__spider = <name>;`.
    static func transform(source: String) throws -> (script: String, hadCheerioImport: Bool) {
        let hadCheerioImport = source.contains("cheerio")
        var src = source
        if let importRegex = try? NSRegularExpression(pattern: #"(?m)^[ \t]*import\s[^;]*;\s*$"#, options: []) {
            let range = NSRange(src.startIndex..., in: src)
            src = importRegex.stringByReplacingMatches(in: src, options: [], range: range, withTemplate: "")
        }
        let exportPattern = #"export\s*\{([\s\S]*?)\};?\s*$"#
        guard let exportRegex = try? NSRegularExpression(pattern: exportPattern, options: []),
              let match = exportRegex.firstMatch(in: src, options: [], range: NSRange(src.startIndex..., in: src)),
              match.numberOfRanges >= 2,
              let groupRange = Range(match.range(at: 1), in: src),
              let fullRange = Range(match.range, in: src) else {
            // Fallback: `export default X` form.
            if let range = src.range(of: "export default", options: .backwards) {
                src = src.replacingCharacters(in: range, with: "globalThis.__spider =")
                return (src, hadCheerioImport)
            }
            throw PluginError.loadFailed("Spider 没有 export default，不是可加载的爬虫")
        }
        let exportList = String(src[groupRange])
        guard let defRange = exportList.range(of: #"[A-Za-z_$][A-Za-z0-9_$]*\s+as\s+default"#, options: .regularExpression) else {
            throw PluginError.loadFailed("Spider 没有 default 导出")
        }
        let defName = exportList[defRange].components(separatedBy: "as").first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !defName.isEmpty else {
            throw PluginError.loadFailed("Spider 没有 default 导出")
        }
        let rebind = hadCheerioImport ? "\nvar cheerio = globalThis.__cheerio;\n" : ""
        src = src.replacingCharacters(in: fullRange, with: rebind + "\nglobalThis.__spider = \(defName);\n")
        return (src, hadCheerioImport)
    }

    // MARK: - Cheerio (optional, lazy)

    /// Only Hongguo imports cheerio, and only its `catalog()` hot-rank
    /// fallback uses it. The pinned jsDelivr browser build
    /// (`cheerio@1.0.0/dist/browser/cheerio.min.js`) is an ES module,
    /// not a classic script, so evaluating it in JavaScriptCore fails
    /// with a syntax error — that is expected and harmless: the
    /// primary rank parse runs first, and when the fallback cannot run
    /// the category call fails cleanly (the client maps it to an empty
    /// list) instead of crashing. The fetch is still attempted and
    /// cached, so a future classic build would just work.
    private func ensureCheerioIfNeeded() async {
        guard hadCheerioImport else { return }
        let already = jsQueue.sync { cheerioAttempted }
        if already { return }
        jsQueue.sync { cheerioAttempted = true }
        let url = URL(string: "https://cdn.jsdelivr.net/npm/cheerio@1.0.0/dist/browser/cheerio.min.js")!
        var source: String?
        if let cached = try? String(contentsOf: cheerioCacheFile, encoding: .utf8), !cached.isEmpty {
            source = cached
        } else if let (data, response) = try? await URLSession.shared.data(from: url),
                  let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode),
                  !data.isEmpty, data.count <= PluginLimits.maxSourceBytes {
            source = String(decoding: data, as: UTF8.self)
            try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            try? source?.write(to: cheerioCacheFile, atomically: true, encoding: .utf8)
        }
        guard let source else { return }
        jsQueue.sync {
            guard let ctx = context else { return }
            ctx.evaluateScript(source)
            if ctx.exception != nil {
                // Expected for the current ESM build; leave
                // __cheerio undefined and clear the stale exception.
                ctx.exception = nil
                return
            }
            if let cheerio = ctx.objectForKeyedSubscript("cheerio"), !cheerio.isUndefined {
                ctx.globalObject.setObject(cheerio, forKeyedSubscript: "__cheerio" as NSString)
            }
        }
    }

    // MARK: - JS shim (host globals)

    /// `Buffer` (a `Uint8Array` subclass, so Hongguo's own
    /// `class _Buffer extends globalThis.Buffer` works), `pako.gzip`,
    /// `nativeCrypto`, `CryptoJS`, `local`, `console` and the
    /// synchronous `req`. No backslashes are used in this script so
    /// it survives Swift's multiline-string escaping unchanged.
    private static let shim = """
        var __B64_CHARS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
        var __HEX_CHARS = '0123456789abcdef';
        function __b64encode(bytes) {
          var out = '';
          var i = 0;
          for (; i + 2 < bytes.length; i += 3) {
            var n = (bytes[i] << 16) | (bytes[i + 1] << 8) | bytes[i + 2];
            out += __B64_CHARS[(n >> 18) & 63] + __B64_CHARS[(n >> 12) & 63] + __B64_CHARS[(n >> 6) & 63] + __B64_CHARS[n & 63];
          }
          var rem = bytes.length - i;
          if (rem === 1) {
            var n1 = bytes[i] << 16;
            out += __B64_CHARS[(n1 >> 18) & 63] + __B64_CHARS[(n1 >> 12) & 63] + '==';
          } else if (rem === 2) {
            var n2 = (bytes[i] << 16) | (bytes[i + 1] << 8);
            out += __B64_CHARS[(n2 >> 18) & 63] + __B64_CHARS[(n2 >> 12) & 63] + __B64_CHARS[(n2 >> 6) & 63] + '=';
          }
          return out;
        }
        function __b64decode(str) {
          var clean = '';
          for (var i = 0; i < str.length; i++) {
            var c = str.charAt(i);
            if (__B64_CHARS.indexOf(c) >= 0) clean += c;
          }
          var out = new Uint8Array(Math.floor(clean.length * 3 / 4));
          var at = 0;
          for (var j = 0; j + 3 < clean.length; j += 4) {
            var n = (__B64_CHARS.indexOf(clean.charAt(j)) << 18) | (__B64_CHARS.indexOf(clean.charAt(j + 1)) << 12) | (__B64_CHARS.indexOf(clean.charAt(j + 2)) << 6) | __B64_CHARS.indexOf(clean.charAt(j + 3));
            out[at++] = (n >> 16) & 255;
            out[at++] = (n >> 8) & 255;
            out[at++] = n & 255;
          }
          var rem = clean.length - j;
          if (rem === 2) {
            var n2 = (__B64_CHARS.indexOf(clean.charAt(j)) << 18) | (__B64_CHARS.indexOf(clean.charAt(j + 1)) << 12);
            out[at++] = (n2 >> 16) & 255;
          } else if (rem === 3) {
            var n3 = (__B64_CHARS.indexOf(clean.charAt(j)) << 18) | (__B64_CHARS.indexOf(clean.charAt(j + 1)) << 12) | (__B64_CHARS.indexOf(clean.charAt(j + 2)) << 6);
            out[at++] = (n3 >> 16) & 255;
            out[at++] = (n3 >> 8) & 255;
          }
          return out.subarray(0, at);
        }
        function __hexDecode(str) {
          var clean = '';
          for (var i = 0; i < str.length; i++) {
            var c = str.charAt(i);
            if (__HEX_CHARS.indexOf(c.toLowerCase()) >= 0) clean += c.toLowerCase();
          }
          var out = new Uint8Array(Math.floor(clean.length / 2));
          for (var j = 0; j + 1 < clean.length; j += 2) {
            out[j / 2] = parseInt(clean.charAt(j) + clean.charAt(j + 1), 16);
          }
          return out;
        }
        function __utf8encode(str) {
          if (typeof TextEncoder !== 'undefined') return new TextEncoder().encode(str);
          var out = [];
          for (var i = 0; i < str.length; i++) {
            var code = str.charCodeAt(i);
            if (code < 128) { out.push(code); }
            else if (code < 2048) { out.push(192 | (code >> 6), 128 | (code & 63)); }
            else if (code >= 55296 && code < 57344) {
              var next = str.charCodeAt(i + 1);
              var point = 65536 + ((code - 55296) << 10) + (next - 56320);
              out.push(240 | (point >> 18), 128 | ((point >> 12) & 63), 128 | ((point >> 6) & 63), 128 | (point & 63));
              i++;
            } else { out.push(224 | (code >> 12), 128 | ((code >> 6) & 63), 128 | (code & 63)); }
          }
          return new Uint8Array(out);
        }
        function __utf8decode(bytes) {
          if (typeof TextDecoder !== 'undefined') return new TextDecoder('utf-8').decode(bytes);
          var out = '';
          var i = 0;
          while (i < bytes.length) {
            var b = bytes[i];
            if (b < 128) { out += String.fromCharCode(b); i++; }
            else if (b >= 192 && b < 224) { out += String.fromCharCode(((b & 31) << 6) | (bytes[i + 1] & 63)); i += 2; }
            else if (b >= 224 && b < 240) { out += String.fromCharCode(((b & 15) << 12) | ((bytes[i + 1] & 63) << 6) | (bytes[i + 2] & 63)); i += 3; }
            else { i += 4; }
          }
          return out;
        }
        class Buffer extends Uint8Array {
          constructor(arg, byteOffset, length) {
            if (typeof arg === 'number') { super(arg); }
            else if (arg instanceof ArrayBuffer) {
              if (byteOffset !== undefined) { super(arg, byteOffset, length); }
              else { super(arg); }
            }
            else if (ArrayBuffer.isView(arg)) { super(new Uint8Array(arg.buffer, arg.byteOffset, arg.byteLength)); }
            else if (Array.isArray(arg)) { super(arg); }
            else { super(0); }
          }
          static from(value, encoding) {
            if (typeof value === 'string') {
              var enc = (encoding || 'utf8').toLowerCase();
              if (enc === 'hex') return new Buffer(__hexDecode(value));
              if (enc === 'base64' || enc === 'base64url') return new Buffer(__b64decode(value));
              if (enc === 'latin1' || enc === 'binary' || enc === 'ascii') {
                var latin = new Uint8Array(value.length);
                for (var i = 0; i < value.length; i++) latin[i] = value.charCodeAt(i) & 255;
                return new Buffer(latin);
              }
              return new Buffer(__utf8encode(value));
            }
            if (value instanceof ArrayBuffer) return new Buffer(new Uint8Array(value));
            if (ArrayBuffer.isView(value)) return new Buffer(new Uint8Array(value.buffer, value.byteOffset, value.byteLength));
            if (Array.isArray(value)) return new Buffer(Uint8Array.from(value));
            if (value && typeof value === 'object' && Array.isArray(value.data)) return new Buffer(Uint8Array.from(value.data));
            return new Buffer(0);
          }
          static alloc(size, fill, encoding) {
            var b = new Buffer(size);
            if (fill !== undefined && fill !== null) {
              if (typeof fill === 'string') {
                var f = Buffer.from(fill, encoding);
                for (var i = 0; i < b.length; i++) b[i] = f[i % f.length];
              } else { b.fill(fill); }
            }
            return b;
          }
          static allocUnsafe(size) { return new Buffer(size); }
          static concat(list, totalLength) {
            var total = 0;
            if (totalLength === undefined) {
              for (var i = 0; i < list.length; i++) total += list[i].length;
            } else { total = totalLength; }
            var out = new Buffer(total);
            var at = 0;
            for (var j = 0; j < list.length; j++) {
              var item = list[j];
              var n = Math.min(item.length, total - at);
              out.set(item.subarray(0, n), at);
              at += n;
            }
            return out;
          }
          static isBuffer(value) { return value instanceof Uint8Array; }
          static byteLength(value, encoding) {
            if (typeof value === 'string') return Buffer.from(value, encoding).length;
            if (ArrayBuffer.isView(value)) return value.byteLength;
            return 0;
          }
          toString(encoding) {
            var enc = (encoding || 'utf8').toLowerCase();
            if (enc === 'hex') {
              var hex = '';
              for (var i = 0; i < this.length; i++) hex += __HEX_CHARS[this[i] >> 4] + __HEX_CHARS[this[i] & 15];
              return hex;
            }
            if (enc === 'base64' || enc === 'base64url') return __b64encode(this);
            if (enc === 'latin1' || enc === 'binary' || enc === 'ascii') {
              var latin = '';
              for (var j = 0; j < this.length; j++) latin += String.fromCharCode(this[j]);
              return latin;
            }
            return __utf8decode(this);
          }
          subarray(begin, end) { return Buffer.from(Uint8Array.prototype.subarray.call(this, begin, end)); }
          slice(begin, end) { return Buffer.from(Uint8Array.prototype.slice.call(this, begin, end)); }
          copy(target, targetStart, sourceStart, sourceEnd) {
            var start = sourceStart || 0;
            var end = sourceEnd === undefined ? this.length : sourceEnd;
            var bytes = Uint8Array.prototype.subarray.call(this, start, Math.min(end, start + target.length - (targetStart || 0)));
            target.set(bytes, targetStart || 0);
            return bytes.length;
          }
          toJSON() { return { type: 'Buffer', data: Array.from(this) }; }
          write(string, offset, encoding) {
            var src = Buffer.from(string, encoding);
            var at = offset || 0;
            var n = Math.min(src.length, this.length - at);
            this.set(src.subarray(0, n), at);
            return n;
          }
          readUInt8(offset) { return this[offset || 0]; }
          writeUInt8(value, offset) { this[offset || 0] = value & 255; return (offset || 0) + 1; }
          readUInt16BE(offset) { return new DataView(this.buffer, this.byteOffset, this.byteLength).getUint16(offset || 0, false); }
          readUInt16LE(offset) { return new DataView(this.buffer, this.byteOffset, this.byteLength).getUint16(offset || 0, true); }
          readUInt32BE(offset) { return new DataView(this.buffer, this.byteOffset, this.byteLength).getUint32(offset || 0, false); }
          readUInt32LE(offset) { return new DataView(this.buffer, this.byteOffset, this.byteLength).getUint32(offset || 0, true); }
          writeUInt32BE(value, offset) { new DataView(this.buffer, this.byteOffset, this.byteLength).setUint32(offset || 0, value, false); return (offset || 0) + 4; }
          writeUInt32LE(value, offset) { new DataView(this.buffer, this.byteOffset, this.byteLength).setUint32(offset || 0, value, true); return (offset || 0) + 4; }
          writeFloatLE(value, offset) { new DataView(this.buffer, this.byteOffset, this.byteLength).setFloat32(offset || 0, value, true); return (offset || 0) + 4; }
          readBigUInt64LE(offset) { return new DataView(this.buffer, this.byteOffset, this.byteLength).getBigUint64(offset || 0, true); }
          writeBigUInt64LE(value, offset) { new DataView(this.buffer, this.byteOffset, this.byteLength).setBigUint64(offset || 0, value, true); return (offset || 0) + 8; }
          writeBigUInt64BE(value, offset) { new DataView(this.buffer, this.byteOffset, this.byteLength).setBigUint64(offset || 0, value, false); return (offset || 0) + 8; }
        }
        globalThis.Buffer = Buffer;
        var console = {
          log: function () { __hostLog(Array.prototype.join.call(arguments, ' ')); },
          warn: function () { __hostLog(Array.prototype.join.call(arguments, ' ')); },
          error: function () { __hostLog(Array.prototype.join.call(arguments, ' ')); }
        };
        globalThis.req = function (url, options) {
          var raw = __hostReq(JSON.stringify({ url: String(url), options: options || {} }));
          return JSON.parse(raw);
        };
        globalThis.pako = {
          gzip: function (data) {
            var bytes = data instanceof Uint8Array ? data : Buffer.from(data);
            return Buffer.from(__hostGzip(__b64encode(bytes)), 'base64');
          },
          ungzip: function (data) {
            var bytes = data instanceof Uint8Array ? data : Buffer.from(data);
            return Buffer.from(__hostGunzip(__b64encode(bytes)), 'base64');
          }
        };
        globalThis.nativeCrypto = function (request) {
          var out = JSON.parse(__hostNativeCrypto(JSON.stringify(request || {})));
          if (out.error) throw new Error(out.error);
          return out;
        };
        globalThis.CryptoJS = {
          MD5: function (text) { return { toString: function () { return __hostCryptoHash('md5', String(text)); } }; },
          SHA256: function (text) { return { toString: function () { return __hostCryptoHash('sha256', String(text)); } }; },
          SHA1: function (text) { return { toString: function () { return __hostCryptoHash('sha1', String(text)); } }; },
          enc: { Hex: {}, Utf8: {}, Base64: {} }
        };
        globalThis.local = {
          get: function (site, key) { return __hostLocalGet(String(site), String(key)); },
          set: function (site, key, value) { __hostLocalSet(String(site), String(key), value == null ? '' : String(value)); }
        };
        """

    // MARK: - Host surface

    private func installHost(into ctx: JSContext) {
        let log: @convention(block) (JSValue?) -> Void = { [weak self] value in
            guard let self else { return }
            print("[tvbox-spider \(self.config.name)] " + (value?.toString() ?? "nil"))
        }
        ctx.globalObject.setObject(log, forKeyedSubscript: "__hostLog" as NSString)

        // Synchronous req: blocks the JS queue on a semaphore while the
        // URLSession work runs on its own queues. Racers/hedge fan out
        // on a global queue; the first 2xx/3xx answer wins.
        let req: @convention(block) (JSValue?) -> JSValue? = { [weak self] json in
            guard let self, let current = JSContext.current() else { return nil }
            guard let text = json?.toString(),
                  let data = text.data(using: .utf8),
                  let request = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let urlString = request["url"] as? String else {
                return JSValue(object: #"{"code":0,"headers":{},"content":"","cookies":{}}"#, in: current)
            }
            let options = request["options"] as? [String: Any] ?? [:]
            let reply = self.performReq(urlString: urlString, options: options)
            let payload: String
            do {
                payload = String(decoding: try JSONSafety.jsonData(from: reply), as: UTF8.self)
            } catch {
                payload = #"{"code":0,"headers":{},"content":"","cookies":{}}"#
            }
            return JSValue(object: payload, in: current)
        }
        ctx.globalObject.setObject(req, forKeyedSubscript: "__hostReq" as NSString)

        let nativeCrypto: @convention(block) (JSValue?) -> JSValue? = { [weak self] json in
            guard let self, let current = JSContext.current() else { return nil }
            guard let text = json?.toString(),
                  let data = text.data(using: .utf8),
                  let request = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                return JSValue(object: #"{"error":"bad nativeCrypto request"}"#, in: current)
            }
            let result = self.nativeCrypto(request)
            let payload = (try? String(decoding: JSONSafety.jsonData(from: result), as: UTF8.self))
                ?? #"{"error":"nativeCrypto failed"}"#
            return JSValue(object: payload, in: current)
        }
        ctx.globalObject.setObject(nativeCrypto, forKeyedSubscript: "__hostNativeCrypto" as NSString)

        let gzip: @convention(block) (JSValue?) -> JSValue? = { value in
            guard let current = JSContext.current() else { return nil }
            guard let base64 = value?.toString(),
                  let data = Data(base64Encoded: base64),
                  let gzipped = Self.gzip(data) else {
                return JSValue(object: "", in: current)
            }
            return JSValue(object: gzipped.base64EncodedString(), in: current)
        }
        ctx.globalObject.setObject(gzip, forKeyedSubscript: "__hostGzip" as NSString)

        let gunzip: @convention(block) (JSValue?) -> JSValue? = { value in
            guard let current = JSContext.current() else { return nil }
            guard let base64 = value?.toString(),
                  let data = Data(base64Encoded: base64),
                  let plain = Self.gunzip(data) else {
                return JSValue(object: "", in: current)
            }
            return JSValue(object: plain.base64EncodedString(), in: current)
        }
        ctx.globalObject.setObject(gunzip, forKeyedSubscript: "__hostGunzip" as NSString)

        let hash: @convention(block) (JSValue?, JSValue?) -> JSValue? = { alg, text in
            guard let current = JSContext.current() else { return nil }
            let algorithm = (alg?.toString() ?? "md5").lowercased()
            let bytes = Array((text?.toString() ?? "").utf8)
            switch algorithm {
            case "md5": return JSValue(object: Self.encode(IDuanJuRuntime.md5(bytes), as: "hex"), in: current)
            case "sha256": return JSValue(object: Self.encode(IDuanJuRuntime.sha256(bytes), as: "hex"), in: current)
            case "sha1": return JSValue(object: Self.encode(Self.sha1(bytes), as: "hex"), in: current)
            case "sha512": return JSValue(object: Self.encode(Self.sha512(bytes), as: "hex"), in: current)
            default: return JSValue(object: "", in: current)
            }
        }
        ctx.globalObject.setObject(hash, forKeyedSubscript: "__hostCryptoHash" as NSString)

        // Per-site storage, isolated by config id in UserDefaults.
        let localGet: @convention(block) (JSValue?, JSValue?) -> JSValue? = { [weak self] site, key in
            guard let self, let current = JSContext.current() else { return nil }
            let value = UserDefaults.standard.string(forKey: self.localPrefix + (site?.toString() ?? "") + "." + (key?.toString() ?? "")) ?? ""
            return JSValue(object: value, in: current)
        }
        ctx.globalObject.setObject(localGet, forKeyedSubscript: "__hostLocalGet" as NSString)

        let localSet: @convention(block) (JSValue?, JSValue?, JSValue?) -> Void = { [weak self] site, key, value in
            guard let self else { return }
            UserDefaults.standard.set(value?.toString() ?? "", forKey: self.localPrefix + (site?.toString() ?? "") + "." + (key?.toString() ?? ""))
        }
        ctx.globalObject.setObject(localSet, forKeyedSubscript: "__hostLocalSet" as NSString)
    }

    // MARK: - Synchronous HTTP (req)

    private struct AttemptResult {
        var code: Int
        var headers: [String: String]
        var data: Data
        var cookies: [String: String]
    }

    private func performReq(urlString: String, options: [String: Any]) -> [String: Any] {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host != nil else {
            return ["code": 0, "headers": [String: String](), "content": "", "cookies": [String: String]()]
        }
        let timeoutMs = (options["timeout"] as? NSNumber)?.doubleValue ?? 15_000
        let timeout = min(max(timeoutMs, 1_000), 30_000) / 1_000
        let racers = max(1, min((options["racers"] as? NSNumber)?.intValue ?? 1, 4))
        let hedgeMs = (options["hedge"] as? NSNumber)?.doubleValue ?? 0

        let group = DispatchGroup()
        let lock = NSLock()
        var best: AttemptResult?
        var first: AttemptResult?
        var tasks: [URLSessionTask] = []
        let note: (AttemptResult) -> Void = { result in
            lock.lock()
            defer { lock.unlock() }
            if first == nil { first = result }
            if best == nil, (200..<400).contains(result.code) {
                best = result
                for task in tasks { task.cancel() }
            }
        }
        for index in 0..<racers {
            group.enter()
            let delay = hedgeMs > 0 ? hedgeMs * Double(index) / 1_000 : 0
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self else { group.leave(); return }
                lock.lock()
                let alreadyWon = best != nil
                lock.unlock()
                if alreadyWon { group.leave(); return }
                let result = self.singleAttempt(url: url, options: options, timeout: timeout) { task in
                    lock.lock()
                    tasks.append(task)
                    lock.unlock()
                }
                note(result)
                group.leave()
            }
        }
        let waitSeconds = timeout + (hedgeMs > 0 ? hedgeMs * Double(racers - 1) / 1_000 : 0) + 5
        if group.wait(timeout: .now() + waitSeconds) == .timedOut {
            lock.lock()
            for task in tasks { task.cancel() }
            lock.unlock()
        }
        let winner = best ?? first
        let code = winner?.code ?? 0
        let headers = winner?.headers ?? [:]
        let data = winner.map { Data($0.data.prefix(PluginLimits.maxFetchBytes)) } ?? Data()
        let cookies = winner?.cookies ?? cookieStore.cookies(for: url, jar: (options["jar"] as? String) ?? "default")
        return [
            "code": code,
            "headers": headers,
            "content": String(decoding: data, as: UTF8.self),
            "cookies": cookies,
        ]
    }

    private func singleAttempt(url: URL, options: [String: Any], timeout: TimeInterval, onTaskCreated: ((URLSessionTask) -> Void)? = nil) -> AttemptResult {
        var request = URLRequest(url: url)
        request.httpMethod = ((options["method"] as? String) ?? "GET").uppercased()
        request.timeoutInterval = timeout
        if let headers = options["headers"] as? [String: Any] {
            for (key, value) in headers { request.setValue("\(value)", forHTTPHeaderField: key) }
        }
        if let base64 = options["bodyBase64"] as? String, let body = Data(base64Encoded: base64) {
            request.httpBody = body
        } else if let body = options["body"] as? String {
            request.httpBody = body.data(using: .utf8)
        }
        let jarId = (options["jar"] as? String) ?? "default"
        let sendCookies = (options["cookies"] as? NSNumber)?.boolValue ?? true
        if sendCookies, request.value(forHTTPHeaderField: "Cookie") == nil {
            var cookieURLs = [url]
            if let cookiesFor = options["cookiesFor"] as? String, let extra = URL(string: cookiesFor) {
                cookieURLs.append(extra)
            }
            let fields = cookieStore.headerFields(for: cookieURLs, jar: jarId)
            if !fields.isEmpty { request.setValue(fields, forHTTPHeaderField: "Cookie") }
        }
        let followRedirect = (options["redirect"] as? NSNumber)?.boolValue ?? true

        var result = AttemptResult(code: 0, headers: [:], data: Data(), cookies: [:])
        let semaphore = DispatchSemaphore(value: 0)
        let task = session.dataTask(with: request) { [weak self] data, response, _ in
            defer { semaphore.signal() }
            guard let self else { return }
            guard let data, let http = response as? HTTPURLResponse else { return }
            var headers: [String: String] = [:]
            for (key, value) in http.allHeaderFields {
                let name = String(describing: key).lowercased()
                let text = String(describing: value)
                if let existing = headers[name] { headers[name] = existing + ", " + text } else { headers[name] = text }
            }
            let responseCookies = HTTPCookie.cookies(withResponseHeaderFields: headers, for: url)
            self.cookieStore.store(responseCookies, jar: jarId)
            var merged = self.cookieStore.cookies(for: url, jar: jarId)
            for cookie in responseCookies { merged[cookie.name] = cookie.value }
            result = AttemptResult(code: http.statusCode, headers: headers, data: data, cookies: merged)
        }
        sessionDelegate.setFollowRedirect(followRedirect, for: task)
        onTaskCreated?(task)
        task.resume()
        if semaphore.wait(timeout: .now() + timeout + 2) == .timedOut {
            task.cancel()
        }
        sessionDelegate.clear(task: task)
        return result
    }

    // MARK: - nativeCrypto

    /// Mirrors the Node host stub: `{op:"random"}` → `{data: base64}`,
    /// `{op:"hash", alg, data: base64}` (or `dataText: utf8`, which
    /// Bilibili passes) → `{hex}`, `{op:"aes", mode:"CBC", …}` →
    /// `{data: base64}`. Hash/AES reuse `IDuanJuRuntime`'s
    /// CommonCrypto helpers; SHA-512 has no such helper there, so it
    /// is implemented here with `CC_SHA512`.
    private func nativeCrypto(_ request: [String: Any]) -> [String: Any] {
        switch (request["op"] as? String ?? "").lowercased() {
        case "random":
            let count = max(1, min((request["count"] as? NSNumber)?.intValue ?? 16, 64))
            var bytes = [UInt8](repeating: 0, count: count)
            for index in bytes.indices { bytes[index] = UInt8.random(in: 0...255) }
            return ["data": Data(bytes).base64EncodedString()]
        case "hash":
            let alg = (request["alg"] as? String ?? "md5").lowercased().replacingOccurrences(of: "-", with: "")
            let bytes: [UInt8]
            if let base64 = request["data"] as? String, let data = Data(base64Encoded: base64) {
                bytes = [UInt8](data)
            } else {
                bytes = Array((request["dataText"] as? String ?? "").utf8)
            }
            switch alg {
            case "md5": return ["hex": Self.encode(IDuanJuRuntime.md5(bytes), as: "hex")]
            case "sha256": return ["hex": Self.encode(IDuanJuRuntime.sha256(bytes), as: "hex")]
            case "sha512": return ["hex": Self.encode(Self.sha512(bytes), as: "hex")]
            case "sha1": return ["hex": Self.encode(Self.sha1(bytes), as: "hex")]
            default: return ["error": "nativeCrypto: unknown hash \(alg)"]
            }
        case "aes":
            guard let key = request["key"] as? String,
                  let iv = request["iv"] as? String,
                  let data = request["data"] as? String else {
                return ["error": "nativeCrypto: aes needs key/iv/data"]
            }
            let encrypt = (request["encrypt"] as? NSNumber)?.boolValue ?? true
            let padding = (request["padding"] as? NSNumber)?.boolValue ?? true
            let out = IDuanJuRuntime.aes([
                "key": key, "keyEncoding": "base64",
                "data": data, "in": "base64", "out": "base64",
                "iv": iv, "ivEncoding": "base64",
                "op": encrypt ? "encrypt" : "decrypt",
                "mode": "cbc",
                "padding": padding ? "pkcs7" : "none",
            ])
            guard let out else { return ["error": "nativeCrypto: aes failed"] }
            return ["data": out]
        default:
            return ["error": "nativeCrypto: unknown op \(request["op"] as? String ?? "")"]
        }
    }

    // MARK: - Crypto / codec primitives (local additions)

    private static func encode(_ bytes: [UInt8], as encoding: String) -> String {
        IDuanJuRuntime.encode(bytes, as: encoding)
    }

    private static func sha512(_ bytes: [UInt8]) -> [UInt8] {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA512_DIGEST_LENGTH))
        bytes.withUnsafeBytes { buffer in
            if let base = buffer.baseAddress { CC_SHA512(base, CC_LONG(bytes.count), &digest) }
        }
        return digest
    }

    private static func sha1(_ bytes: [UInt8]) -> [UInt8] {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        bytes.withUnsafeBytes { buffer in
            if let base = buffer.baseAddress { CC_SHA1(base, CC_LONG(bytes.count), &digest) }
        }
        return digest
    }

    // MARK: - gzip (Compression has no gzip codec; wrap raw deflate)

    private static let crcTable: [UInt32] = {
        (0..<256).map { index in
            var crc = UInt32(index)
            for _ in 0..<8 { crc = (crc & 1) == 1 ? 0xEDB88320 ^ (crc >> 1) : crc >> 1 }
            return crc
        }
    }()

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data { crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFF_FFFF
    }

    private static func deflate(_ data: Data) -> Data? {
        let src = [UInt8](data)
        var capacity = max(1024, src.count + src.count / 4 + 64)
        for _ in 0..<4 {
            var dst = [UInt8](repeating: 0, count: capacity)
            let written = src.withUnsafeBytes { srcPtr in
                dst.withUnsafeMutableBytes { dstPtr in
                    compression_encode_buffer(
                        dstPtr.baseAddress!.assumingMemoryBound(to: UInt8.self), capacity,
                        srcPtr.baseAddress!.assumingMemoryBound(to: UInt8.self), src.count,
                        nil, COMPRESSION_ZLIB)
                }
            }
            if written > 0 { return Data(dst.prefix(written)) }
            capacity *= 2
        }
        return nil
    }

    /// gzip = 10-byte header + raw deflate + CRC32 + ISIZE. The zlib
    /// stream from `COMPRESSION_ZLIB` is header (2 bytes) + deflate +
    /// Adler-32 (4 bytes); strip both ends.
    static func gzip(_ data: Data) -> Data? {
        guard let zlib = deflate(data), zlib.count > 6 else { return nil }
        let raw = zlib.dropFirst(2).dropLast(4)
        var out = Data([0x1F, 0x8B, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x03])
        out.append(contentsOf: raw)
        var crc = crc32(data).littleEndian
        var size = UInt32(data.count & 0xFFFF_FFFF).littleEndian
        out.append(Data(bytes: &crc, count: 4))
        out.append(Data(bytes: &size, count: 4))
        return out
    }

    /// Best-effort gunzip (spiders only use `gzip`; provided so
    /// `pako.ungzip` exists). Rebuilds a zlib stream around the raw
    /// deflate payload and decodes it.
    static func gunzip(_ data: Data) -> Data? {
        guard data.count > 18, data[0] == 0x1F, data[1] == 0x8B, data[2] == 0x08 else { return nil }
        let flags = data[3]
        guard flags == 0 else { return nil }
        let raw = Data(data.dropFirst(10).dropLast(8))
        var zlib = Data([0x78, 0x9C])
        zlib.append(raw)
        let src = [UInt8](zlib)
        var capacity = max(1024, raw.count * 4)
        for _ in 0..<4 {
            var dst = [UInt8](repeating: 0, count: capacity)
            let written = src.withUnsafeBytes { srcPtr in
                dst.withUnsafeMutableBytes { dstPtr in
                    compression_decode_buffer(
                        dstPtr.baseAddress!.assumingMemoryBound(to: UInt8.self), capacity,
                        srcPtr.baseAddress!.assumingMemoryBound(to: UInt8.self), src.count,
                        nil, COMPRESSION_ZLIB)
                }
            }
            if written > 0 { return Data(dst.prefix(written)) }
            capacity *= 2
        }
        return nil
    }
}

// MARK: - Per-jar cookie store (one HTTPCookie set per jar id)

private final class SpiderCookieStore {
    private var jars: [String: [HTTPCookie]] = [:]
    private let lock = NSLock()

    func cookies(for url: URL, jar: String) -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        var out: [String: String] = [:]
        for cookie in jars[jar] ?? [] where cookieMatches(cookie, url: url) { out[cookie.name] = cookie.value }
        return out
    }

    func headerFields(for urls: [URL], jar: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        var out: [String: String] = [:]
        for url in urls {
            for cookie in jars[jar] ?? [] where cookieMatches(cookie, url: url) { out[cookie.name] = cookie.value }
        }
        return out.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: "; ")
    }

    func store(_ cookies: [HTTPCookie], jar: String) {
        guard !cookies.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        var current = jars[jar] ?? []
        for cookie in cookies {
            current.removeAll { $0.name == cookie.name && $0.domain == cookie.domain && $0.path == cookie.path }
            if cookie.expiresDate.map({ $0 > Date() }) ?? true { current.append(cookie) }
        }
        jars[jar] = current
    }

    private func cookieMatches(_ cookie: HTTPCookie, url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        let domain = cookie.domain.lowercased()
        if cookie.isSessionOnly == false, let expires = cookie.expiresDate, expires <= Date() { return false }
        if host == domain || host.hasSuffix(domain) { return true }
        if domain.hasPrefix("."), host.hasSuffix(domain) { return true }
        return false
    }
}

// MARK: - Redirect control (per-task follow/don't-follow)

private final class SpiderSessionDelegate: NSObject, URLSessionTaskDelegate {
    private let lock = NSLock()
    private var followRedirect: [Int: Bool] = [:]

    func setFollowRedirect(_ follow: Bool, for task: URLSessionTask) {
        lock.lock()
        defer { lock.unlock() }
        followRedirect[task.taskIdentifier] = follow
    }

    func clear(task: URLSessionTask) {
        lock.lock()
        defer { lock.unlock() }
        followRedirect.removeValue(forKey: task.taskIdentifier)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        lock.lock()
        let follow = followRedirect[task.taskIdentifier] ?? true
        lock.unlock()
        completionHandler(follow ? request : nil)
    }
}

// MARK: - TVBoxSpiderClient: JS sites as MediaItem / Episode
//
// The single entry point the views and SearchService use for
// kind == .js configs. Runtimes are cached per config id (one
// JSContext per site, kept warm across searches and detail pages),
// and the play address of every detail episode is remembered here:
// spider `vod_play_url` entries are *addresses* (`id/vid`,
// `aid_cid_ep`, …), not http URLs, so they cannot live in
// `Episode.playURL` until `play()` resolves them to a direct link.
//
// CMS (kind == .cms) is not touched by anything in this file.
actor TVBoxSpiderClient {
    static let shared = TVBoxSpiderClient()

    /// Playback is limited to DASH segments for a Bilibili spider:
    /// its `play` returns a `.m4s` video-only segment plus a separate
    /// audio segment, and the segment URL requires Referer/UA headers
    /// the player cannot currently send. The badge in 来源管理 uses
    /// this name heuristic only; the actual play path decides from
    /// the returned `dash` object, never from the name.
    static func isBilibiliRestricted(_ config: TVBoxConfig) -> Bool {
        config.name.localizedCaseInsensitiveContains("bili")
            || config.apiURL.absoluteString.localizedCaseInsensitiveContains("bili")
    }

    enum PlayResolution {
        /// A direct stream URL, plus the request headers the spider's
        /// `play` answer says to send with it (Referer / User-Agent).
        /// They used to be dropped here, and some CDNs stall or 403 a
        /// headerless request — which the player then showed as endless
        /// buffering. `KSPlayerEngine` sends them via KSOptions.
        case direct(URL, headers: [String: String])
        case unsupported(String)
        case unavailable
    }

    private struct PlayAddress {
        var configId: String
        var flag: String
        var address: String
    }

    private var runtimes: [String: TVBoxSpiderRuntime] = [:]
    private var playAddresses: [String: PlayAddress] = [:]

    private func runtime(for config: TVBoxConfig) async throws -> TVBoxSpiderRuntime {
        if let existing = runtimes[config.id] { return existing }
        let runtime = TVBoxSpiderRuntime(config: config)
        try await runtime.load()
        runtimes[config.id] = runtime
        return runtime
    }

    func invalidate(configId: String) {
        runtimes.removeValue(forKey: configId)
        playAddresses = playAddresses.filter { $0.value.configId != configId }
    }

    // MARK: Search / latest / categories

    func search(config: TVBoxConfig, query: String) async -> [MediaItem] {
        guard let runtime = try? await runtime(for: config),
              let result = try? await runtime.callJSON("search", arguments: [query, false, 1]) as? [String: Any] else {
            return []
        }
        return mediaItems(from: result, configId: config.id)
    }

    func category(config: TVBoxConfig, id: String, page: Int = 1) async -> [MediaItem] {
        guard let runtime = try? await runtime(for: config),
              let result = try? await runtime.callJSON("category", arguments: [id, page]) as? [String: Any] else {
            return []
        }
        return mediaItems(from: result, configId: config.id)
    }

    func latest(config: TVBoxConfig, limit: Int = 24) async -> [MediaItem] {
        guard let runtime = try? await runtime(for: config),
              let result = try? await runtime.callJSON("homeVod", arguments: []) as? [String: Any] else {
            return []
        }
        return Array(mediaItems(from: result, configId: config.id).prefix(limit))
    }

    func categories(config: TVBoxConfig) async -> [SourceCategory] {
        guard let runtime = try? await runtime(for: config),
              let result = try? await runtime.callJSON("home", arguments: []) as? [String: Any],
              let classes = result["class"] as? [[String: Any]] else {
            return []
        }
        return classes.compactMap { entry in
            guard let id = TVBoxCMSClient.string(entry["type_id"]),
                  let name = TVBoxCMSClient.string(entry["type_name"]) else { return nil }
            return SourceCategory(id: id, name: name, kind: .video)
        }
    }

    // MARK: Detail → episodes

    func episodes(config: TVBoxConfig, item: MediaItem) async -> [Episode] {
        guard let runtime = try? await runtime(for: config),
              let result = try? await runtime.callJSON("detail", arguments: [item.id]) as? [String: Any],
              let vod = (result["list"] as? [[String: Any]])?.first,
              let vodId = TVBoxCMSClient.string(vod["vod_id"]) else {
            return []
        }
        return episodes(from: vod, vodId: vodId, configId: config.id)
    }

    private func episodes(from vod: [String: Any], vodId: String, configId: String) -> [Episode] {
        let froms = TVBoxCMSClient.splitList(TVBoxCMSClient.string(vod["vod_play_from"]))
        let lines = TVBoxCMSClient.splitList(TVBoxCMSClient.string(vod["vod_play_url"]))
        var out: [Episode] = []
        for (lineIndex, line) in lines.enumerated() {
            let flag = lineIndex < froms.count ? froms[lineIndex] : ""
            for segment in line.components(separatedBy: "#") {
                let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let bits = trimmed.components(separatedBy: "$")
                let name: String
                let address: String
                if bits.count >= 2 {
                    name = bits[0].trimmingCharacters(in: .whitespacesAndNewlines)
                    address = bits[1...].joined(separator: "$").trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    name = ""
                    address = trimmed
                }
                guard !address.isEmpty else { continue }
                let index = out.count
                var episode = Episode(
                    id: "\(vodId)#\(lineIndex)#\(index)",
                    mediaId: vodId,
                    index: index,
                    title: name.isEmpty ? "第 \(index + 1) 集" : name
                )
                if let url = TVBoxConfigParser.normalizedURL(address), TVBoxConfigParser.isHTTP(url) {
                    episode.playURL = url
                } else {
                    playAddresses[episode.id] = PlayAddress(configId: configId, flag: flag, address: address)
                }
                out.append(episode)
            }
        }
        return out
    }

    // MARK: Play resolution

    /// Resolve one detail episode to a direct stream URL, keeping the
    /// `header` the spider's `play` answer carries (Referer / UA):
    /// the player sends it with the request. Bilibili is unchanged —
    /// a `dash` object or a bare `.m4s` still comes back unsupported.
    func resolvePlay(config: TVBoxConfig, episode: Episode) async -> PlayResolution {
        if let url = episode.playURL { return .direct(url, headers: [:]) }
        guard let address = playAddresses[episode.id], address.configId == config.id else {
            return .unavailable
        }
        guard let runtime = try? await runtime(for: config),
              let result = try? await runtime.callJSON("play", arguments: [address.flag, address.address]) as? [String: Any] else {
            return .unavailable
        }
        if result["dash"] is [String: Any] {
            return .unsupported("这集只给了 DASH 分段地址（视频和音频是分开的分段），没有可直接播的完整文件，当前播放器还不支持。")
        }
        guard let urlText = result["url"] as? String,
              let url = URL(string: urlText),
              TVBoxConfigParser.isHTTP(url) else {
            return .unavailable
        }
        if url.pathExtension.lowercased() == "m4s" {
            return .unsupported("这集只给了 .m4s 分段地址，没有可直接播的完整文件，当前播放器还不支持。")
        }
        var headers: [String: String] = [:]
        if let raw = result["header"] as? [String: Any] {
            for (key, value) in raw {
                if let text = value as? String, !text.isEmpty { headers[key] = text }
            }
        }
        return .direct(url, headers: headers)
    }

    // MARK: Mapping (TVBox vod dict → MediaItem)

    private func mediaItems(from object: [String: Any], configId: String) -> [MediaItem] {
        guard let list = object["list"] as? [[String: Any]] else { return [] }
        return list.compactMap { mediaItem(from: $0, configId: configId) }
    }

    private func mediaItem(from vod: [String: Any], configId: String) -> MediaItem? {
        guard let vodId = TVBoxCMSClient.string(vod["vod_id"]), !vodId.isEmpty,
              let title = TVBoxCMSClient.string(vod["vod_name"]), !title.isEmpty else { return nil }
        var cover: URL?
        if let pic = TVBoxCMSClient.string(vod["vod_pic"]), !pic.isEmpty {
            cover = TVBoxConfigParser.normalizedURL(pic)
        }
        var tags: [String] = []
        for key in ["type_name", "vod_class"] {
            if let value = TVBoxCMSClient.string(vod[key]) {
                for tag in value.components(separatedBy: ",") {
                    let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty, !tags.contains(trimmed) { tags.append(trimmed) }
                }
            }
        }
        for key in ["vod_area", "vod_lang", "vod_year"] {
            if let value = TVBoxCMSClient.string(vod[key]), !value.isEmpty, !tags.contains(value) {
                tags.append(value)
            }
        }
        let summary = TVBoxCMSClient.string(vod["vod_content"]).map(TVBoxCMSClient.stripHTML)
        return MediaItem(
            id: vodId,
            pluginId: "tvbox:\(configId)",
            kind: .video,
            title: title,
            author: TVBoxCMSClient.string(vod["vod_actor"]) ?? TVBoxCMSClient.string(vod["vod_director"]),
            coverURL: cover,
            description: summary?.isEmpty == false ? summary : nil,
            tags: tags,
            rating: TVBoxCMSClient.double(vod["vod_score"]),
            episodeCount: nil,
            updatedAt: TVBoxCMSClient.date(TVBoxCMSClient.string(vod["vod_time"]))
        )
    }
}
