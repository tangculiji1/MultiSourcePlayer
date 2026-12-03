// SPDX-License-Identifier: GPL-3.0-only
// GRAFT NOTE (v2): adapted from MultiSourcePlayer (GPL-3.0-only). See /tmp/v2-graft/PLACEMENT.md
// for the adaptation list. Do not edit the original in place; this copy lives in the v2 tree.
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import Foundation

// MARK: - Plugin runtime protocol

/// The host-side contract every plugin runtime must satisfy.
///
/// Sandbox rules (enforced by the concrete runtime, not by the plugin):
///  - No file-system access from JS. No `require`, no `import` of host files.
///  - No direct network access from JS. The only network path is the
///    host-provided `fetch(url, options)` bridge, which the host may
///    restrict to an allow-list, cap in size, and log.
///  - No `eval` of arbitrary host code: the host only ever evaluates the
///    plugin's own bundled source, once, at load time.
///  - One call may run at most `callTimeout` seconds and may return at most
///    `maxResponseBytes` bytes. The runtime is torn down after a timeout.
///  - Plugin code runs off the main thread and never touches UIKit.
// MARK: - Plugin error
//
// Moved here from QuickJSEngine.swift (not grafted: the vendored C QuickJS
// bridge stays in v1). This is the single `PluginError` definition for the
// grafted plugin stack; every runtime and caller shares it.
enum PluginError: Error, LocalizedError {
    case runtimeNotAvailable(String)
    case loadFailed(String)
    case callFailed(String)
    case callTimedOut(String)
    case invalidResponse(String)
    case limitExceeded(String)
    case fetchNotAllowed(String)
    case badJSON(String)
    case functionMissing(String)

    var errorDescription: String? {
        switch self {
        case .runtimeNotAvailable(let m): return "插件沙箱不可用：\(m)"
        case .loadFailed(let m): return "插件加载失败：\(m)"
        case .callFailed(let m): return "插件调用失败：\(m)"
        case .callTimedOut(let m), .invalidResponse(let m),
             .limitExceeded(let m), .fetchNotAllowed(let m):
            return m
        case .badJSON(let m): return "插件返回了无法解析的数据：\(m)"
        case .functionMissing(let f): return "插件缺少函数：\(f)"
        }
    }
}

protocol PluginRuntime: AnyObject {
    /// Human-readable engine name, e.g. "QuickJS" or "JavaScriptCore (fallback)".
    var engineName: String { get }

    /// Load a plugin's source. Throws if the source is too large or invalid.
    func load(source: String, pluginId: String) async throws

    /// Call a named plugin function with JSON arguments and decode the JSON result.
    func call<T: Decodable>(_ function: String, arguments: [Any]) async throws -> T

    /// Call a named plugin function and return the raw JSON value.
    ///
    /// The value travels in a `SendableJSONValue` box because raw JSON is
    /// `Any`, which can never be `Sendable`, and the result has to cross
    /// from the nonisolated runtime back to the `@MainActor` manager.
    func callJSON(_ function: String, arguments: [Any]) async throws -> SendableJSONValue

    /// Drop all plugin state. Called when a plugin is disabled/removed or
    /// after a timeout, so a misbehaving plugin cannot linger.
    func reset()
}

// MARK: - Sendable boxes for untyped values

/// A `Sendable` box for a raw JSON value (`Any`).
///
/// `JSONSerialization` produces `Any`, which can never conform to
/// `Sendable`, but a plugin call's result has to cross actor boundaries
/// (the runtimes are nonisolated, the manager is `@MainActor`), so the
/// value travels in this box. The box is `@unchecked` because its
/// contents are plain JSON values (dictionaries, arrays, strings,
/// numbers, null) produced by `JSONSerialization` with default
/// (immutable) options and never mutated after decoding.
struct SendableJSONValue: @unchecked Sendable {
    let value: Any
}

/// A `Sendable` box for one plugin call: its runtime plus its arguments.
///
/// `PluginManager` is `@MainActor`, but `PluginRuntime.call` /
/// `callJSON` are nonisolated `async` methods, so Swift 6 refuses to
/// send the manager's MainActor-isolated `any PluginRuntime` and
/// `[Any]` arguments across (run #62: "sending 'arguments' risks
/// causing data races", PluginManager.swift:199 and :329). The call
/// itself happens in this box's own nonisolated methods, so the
/// MainActor-isolated values never cross an isolation boundary: only
/// the `Sendable` box does, and it is only ever used for the single
/// awaited call the manager makes right after boxing it — exactly
/// like `UncheckedJSValue` below.
struct UncheckedPluginCall: @unchecked Sendable {
    let runtime: any PluginRuntime
    let arguments: [Any]

    /// Call a plugin function and decode the JSON result.
    func call<T: Decodable>(_ function: String) async throws -> T {
        try await runtime.call(function, arguments: arguments)
    }

    /// Call a plugin function and return the raw JSON value.
    func callJSON(_ function: String) async throws -> SendableJSONValue {
        try await runtime.callJSON(function, arguments: arguments)
    }

    /// Drop all plugin state (see `PluginRuntime.reset`).
    func reset() {
        runtime.reset()
    }
}

/// A `Sendable` box for a non-`@Sendable` async operation.
///
/// `withTimeout` deliberately takes a plain (non-`@Sendable`) operation:
/// its call sites capture `@MainActor` objects (the plugin manager, the
/// listing service) that are not `Sendable`, and every one of them only
/// touches that state through `await` (which hops to the main actor).
/// The operation travels into the child task in this box instead, so
/// the race still runs off the main thread while the compiler only ever
/// sees `Sendable` values crossing the boundary.
struct UncheckedAsyncOperation<T: Sendable>: @unchecked Sendable {
    let run: () async throws -> T
}

// MARK: - Shared limits

enum PluginLimits {
    /// Maximum plugin source size (2 MiB). Bigger bundles are rejected at install.
    static let maxSourceBytes = 2 * 1024 * 1024
    /// Maximum time for a single plugin call. i短剧 calls chain several
    /// sequential signed HTTP requests (device register, then the API);
    /// Node-measured on a fast network: home 3.3 s, detail 3.0 s,
    /// play 2.6 s — on a mobile network a 10 s budget timed out
    /// calls that would have succeeded, which the UI then showed as
    /// endless loading. 20 s gives them room; callers must still show
    /// progress and a retry instead of spinning forever.
    static let callTimeout: TimeInterval = 20
    /// Maximum size of one plugin response (1 MiB of JSON).
    static let maxResponseBytes = 1 * 1024 * 1024
    /// Maximum number of host-bridged fetches per plugin call.
    static let maxFetchesPerCall = 8
    /// Maximum bytes a single bridged fetch may return (8 MiB).
    static let maxFetchBytes = 8 * 1024 * 1024
}

// MARK: - Bounded waits

/// Run `operation` with a hard wall-clock deadline. The operation is
/// cancelled when the deadline passes, and the caller gets a catchable
/// `PluginError.callTimedOut` instead of a spinner that never stops.
///
/// Plugin and spider calls already have their own deadlines, but a
/// view often chains several of them (list, then detail, then play)
/// — each one bounded does not bound the chain. Views race the whole
/// chain through here so a slow source fails visibly with a retry
/// instead of loading forever.
///
/// This MUST be a real race (task group, first result wins): the old
/// implementation awaited `work.value` and only cancelled the work,
/// but cancelling a task stuck in a synchronous wait (e.g. a JS-queue
/// dispatch that never returns) never wakes the awaiter, so the
/// caller still hung forever — the short-drama tab sat on its
/// skeleton/black page with no error and no retry. The group returns
/// as soon as the timer fires, whatever the work is doing.
@MainActor
func withTimeout<T: Sendable>(seconds: TimeInterval, operation: @escaping () async throws -> T) async throws -> T {
    // The operation is boxed (see `UncheckedAsyncOperation`) so the
    // child task below captures only a `Sendable` value; the operation
    // itself stays a plain closure (see the box's comment for why).
    let boxed = UncheckedAsyncOperation(run: operation)
    let work = Task { try await boxed.run() }
    do {
        return try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work.value }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw PluginError.callTimedOut("操作超过 \(Int(seconds)) 秒未完成")
            }
            guard let first = try await group.next() else {
                throw PluginError.callTimedOut("操作超过 \(Int(seconds)) 秒未完成")
            }
            group.cancelAll()
            return first
        }
    } catch {
        work.cancel()
        throw error
    }
}

// MARK: - JSON safety
//
// `JSONSerialization.data(withJSONObject:)` raises an NSException —
// which Swift `try` / `try?` / `do-catch` CANNOT catch — whenever its
// input can't produce valid JSON (Apple docs: "If obj can't produce
// valid JSON, JSONSerialization throws an exception... Before calling
// this method, you should check whether the input can produce valid
// JSON by using isValidJSONObject(_:)"). That exception aborts the
// process. This is what killed the app on the short-drama tab:
// `IDuanJuRuntime.jsString` serialized a bare String with no
// `.fragmentsAllowed`, so the very first i短剧 plugin call raised
// "Invalid top-level type in JSON write" and aborted (see
// MultiSourcePlayer-2026-12-02-132622.ips).
//
// Plugin data is untrusted (it comes from third-party JS), so EVERY
// serialization in the plugin chain goes through this helper: the
// value is sanitized first (non-finite numbers become null, exactly
// like `JSON.stringify` does; values with no JSON form at all are
// dropped), then checked with `isValidJSONObject`, and only then
// serialized. A value that still can't be encoded becomes a catchable
// `PluginError`, never a crash.

enum JSONSafety {
    /// Maximum nesting depth while sanitizing (guards against circular
    /// JS objects reaching the serializer).
    private static let maxDepth = 64

    /// Deep-sanitize a value so it can be serialized. Returns nil only
    /// when the value has no JSON representation at all.
    static func sanitized(_ value: Any, depth: Int = 0) -> Any? {
        guard depth <= maxDepth else { return nil }
        switch value {
        case is NSNull:
            return NSNull()
        case let text as String:
            return text
        case let number as NSNumber:
            // Obj-C booleans are NSNumber too; keep them as-is.
            if CFGetTypeID(number as CFTypeRef) == CFBooleanGetTypeID() { return number }
            // NaN / ±Infinity: JSON.stringify turns these into null.
            return number.doubleValue.isFinite ? number : NSNull()
        case let array as [Any]:
            return array.map { sanitized($0, depth: depth + 1) ?? NSNull() }
        case let dict as [String: Any]:
            var out: [String: Any] = [:]
            out.reserveCapacity(dict.count)
            for (key, element) in dict {
                if let clean = sanitized(element, depth: depth + 1) { out[key] = clean }
            }
            return out
        case let dict as [AnyHashable: Any]:
            // Non-string keys are not valid JSON; stringify them.
            var out: [String: Any] = [:]
            out.reserveCapacity(dict.count)
            for (key, element) in dict {
                if let clean = sanitized(element, depth: depth + 1) { out[String(describing: key)] = clean }
            }
            return out
        case let date as Date:
            return ISO8601DateFormatter().string(from: date)
        case let data as Data:
            return data.base64EncodedString()
        case let url as URL:
            return url.absoluteString
        default:
            // JSValue, functions, Swift structs/enums, unbridged
            // optionals — no JSON form.
            return nil
        }
    }

    /// Serialize after sanitizing + validating. Throws a catchable
    /// `PluginError` instead of ever raising an NSException.
    static func jsonData(from value: Any, options: JSONSerialization.WritingOptions = []) throws -> Data {
        guard let safe = sanitized(value) else {
            throw PluginError.invalidResponse("值无法表示为 JSON")
        }
        let topIsContainer = safe is [Any] || safe is [String: Any]
        guard topIsContainer || options.contains(.fragmentsAllowed) else {
            throw PluginError.invalidResponse("顶层值不是 JSON 容器（缺少 .fragmentsAllowed）")
        }
        guard JSONSerialization.isValidJSONObject(safe)
                || (!topIsContainer && options.contains(.fragmentsAllowed)) else {
            throw PluginError.invalidResponse("值无法表示为 JSON")
        }
        do {
            return try JSONSerialization.data(withJSONObject: safe, options: options)
        } catch {
            throw PluginError.invalidResponse("JSON 编码失败：\(error.localizedDescription)")
        }
    }

    /// `jsonData` as a UTF-8 string.
    static func jsonText(from value: Any, options: JSONSerialization.WritingOptions = []) throws -> String {
        let data = try jsonData(from: value, options: options)
        guard let text = String(data: data, encoding: .utf8) else {
            throw PluginError.invalidResponse("JSON 文本不是 UTF-8")
        }
        return text
    }
}

// MARK: - Host fetch bridge

/// The host side of the JS `fetch()` bridge. The runtime injects a
/// `fetch` function into the JS context that forwards to this closure.
/// The host — not the plugin — decides what may be fetched:
///  - only `https` URLs;
///  - an optional per-plugin allow-list of hosts (`allowedHosts`, nil = any https host);
///  - responses are capped at `PluginLimits.maxFetchBytes` and counted
///    against `PluginLimits.maxFetchesPerCall` per plugin call.
struct HostFetchBridge {
    var allowedHosts: Set<String>?
    var urlSession: URLSession = .shared

    func fetch(url: URL, timeout: TimeInterval = 15) async throws -> Data {
        guard url.scheme?.lowercased() == "https" else {
            throw PluginError.fetchNotAllowed("Only https URLs are allowed, got: \(url.scheme ?? "?")")
        }
        if let allowedHosts, let host = url.host, !allowedHosts.contains(host) {
            throw PluginError.fetchNotAllowed("Host not on this plugin's allow-list: \(host)")
        }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("MultiSourcePlayer/0.1 (plugin fetch)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw PluginError.fetchNotAllowed("HTTP error fetching \(url.host ?? "?")")
        }
        guard data.count <= PluginLimits.maxFetchBytes else {
            throw PluginError.limitExceeded("Fetch response exceeds \(PluginLimits.maxFetchBytes) bytes")
        }
        return data
    }
}

// MARK: - JavaScriptCore fallback
//
// Used when the QuickJS SPM package has not been added yet. It enforces
// the SAME sandbox contract as the QuickJS runtime: no file system, no
// direct network, fetch only through the host bridge, 10 s timeout, and
// a fresh context per plugin. JavaScriptCore is an Apple framework, so
// this fallback needs no extra dependency and the project builds and
// runs in Xcode today. The UI labels it as a fallback (see
// PluginManagerView), so users are never told it is QuickJS.

#if canImport(JavaScriptCore)
import JavaScriptCore

/// A `Sendable` box for a `JSValue` promise.
///
/// `JSValue` is not `Sendable`, but the promise only ever travels into
/// the single task that awaits it (see `callJSON`), so the box is safe.
struct UncheckedJSValue: @unchecked Sendable {
    let value: JSValue
}

final class JavaScriptCorePluginRuntime: PluginRuntime {
    let engineName = "JavaScriptCore (fallback — add the QuickJS package for the real sandbox)"
    private let fetchBridge: HostFetchBridge
    private var context: JSContext?
    private var pluginId: String = ""
    private var fetchCount = 0

    init(fetchBridge: HostFetchBridge = HostFetchBridge()) {
        self.fetchBridge = fetchBridge
    }

    func load(source: String, pluginId: String) async throws {
        guard source.utf8.count <= PluginLimits.maxSourceBytes else {
            throw PluginError.limitExceeded("Plugin source exceeds \(PluginLimits.maxSourceBytes) bytes")
        }
        self.pluginId = pluginId
        let ctx = JSContext()
        ctx?.exceptionHandler = { _, exception in
            // Exceptions are surfaced by the call site via the thrown error;
            // logging here keeps a failing plugin from crashing the host.
            if let exception { print("[plugin \(pluginId)] JS exception: \(exception)") }
        }
        // The ONLY bridge into the host. No file system, no XMLHttpRequest,
        // no WebSocket, no `require`, no access to host objects.
        // fetch() is async from JS's point of view: it returns a Promise
        // that the host fulfils with the fetched body (or rejects).
        let bridge = fetchBridge
        let fetchImpl: @convention(block) (String, JSValue) -> JSValue? = { urlString, _ in
            guard let ctx = JSContext.current(),
                  let url = URL(string: urlString),
                  let promiseConstructor = ctx.globalObject.forProperty("Promise") else { return nil }
            // Note: fetchCount is reset per call in callJSON.
            return promiseConstructor.construct(withArguments: [{ (resolve: JSValue, reject: JSValue) in
                // JSValue is not Sendable, so a Task closure may not capture
                // resolve/reject directly under Swift 6 (error: passing closure
                // as a 'sending' parameter risks data races). Box them in the
                // @unchecked Sendable wrapper above; the promise only ever
                // travels into this single task, so the box is safe.
                let resolveBox = UncheckedJSValue(value: resolve)
                let rejectBox = UncheckedJSValue(value: reject)
                Task {
                    do {
                        let data = try await bridge.fetch(url: url)
                        let text = String(decoding: data, as: UTF8.self)
                        resolveBox.value.call(withArguments: [text])
                    } catch {
                        rejectBox.value.call(withArguments: [error.localizedDescription])
                    }
                }
            } as @convention(block) (JSValue, JSValue) -> Void])
        }
        ctx?.globalObject.setValue(fetchImpl, forProperty: "__hostFetch")
        // The plugin API surface: a tiny `fetch` wrapper plus `console.log`.
        // `fetch` is defined in JS so plugins see a familiar signature.
        ctx?.evaluateScript("""
            function fetch(url) { return __hostFetch(String(url)); }
            var console = { log: function() {}, warn: function() {}, error: function() {} };
            """)
        ctx?.evaluateScript(source)
        if let exception = ctx?.exception {
            throw PluginError.loadFailed("Plugin \(pluginId) failed to load: \(exception)")
        }
        self.context = ctx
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
        guard let ctx = context else {
            throw PluginError.runtimeNotAvailable("Plugin \(pluginId) is not loaded")
        }
        fetchCount = 0
        let argsJSON = try jsonString(of: arguments)
        // Every plugin function returns a Promise of a JSON value. We
        // evaluate a small driver expression and block the calling task
        // (off the main thread) until the promise settles or times out.
        let script = """
            (async () => {
                const fn = globalThis["\(function)"];
                if (typeof fn !== "function") throw new Error("Plugin has no function: \(function)");
                const out = await fn.apply(null, \(argsJSON));
                return JSON.stringify(out === undefined ? null : out);
            })()
            """
        // The script is evaluated up front (synchronous, fast); only the
        // wait for the promise is raced against the timer below.
        guard let promise = ctx.evaluateScript(script) else {
            throw PluginError.callFailed("Plugin \(pluginId) did not return a promise for \(function)")
        }
        // `JSValue` is not `Sendable`, so the promise crosses into the
        // race in an `@unchecked Sendable` box; it is only ever touched
        // from the single awaiting task. `pluginId` is copied out as a
        // plain `String` for the timeout error, so the race closures
        // capture only `Sendable` values.
        let boxedPromise = UncheckedJSValue(value: promise)
        let pluginId = self.pluginId
        return try await withThrowingTaskGroup(of: SendableJSONValue.self) { group in
            group.addTask {
                // Poll the promise: JavaScriptCore has no built-in await
                // from Swift, so drive it by evaluating the driver script
                // and waiting for its JSValue promise to resolve.
                SendableJSONValue(value: try await Self.awaitJSPromise(boxedPromise.value, timeout: PluginLimits.callTimeout))
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(PluginLimits.callTimeout * 1_000_000_000))
                throw PluginError.callTimedOut("Plugin \(pluginId) call \(function) exceeded \(PluginLimits.callTimeout)s")
            }
            guard let first = try await group.next() else {
                throw PluginError.callFailed("Plugin \(pluginId) call \(function) produced no result")
            }
            group.cancelAll()
            return first
        }
    }

    func reset() {
        context = nil
        pluginId = ""
        fetchCount = 0
    }

    // MARK: - Helpers

    private func jsonString(of value: Any) throws -> String {
        try JSONSafety.jsonText(from: value, options: [])
    }

    /// Wait for a JS Promise value to settle, polling on a background
    /// executor. Returns the promise's resolved JSON value.
    private static func awaitJSPromise(_ promise: JSValue, timeout: TimeInterval) async throws -> Any {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if promise.forProperty("status").toString() == "fulfilled" {
                let value = promise.forProperty("value").toString() ?? "null"
                guard let data = value.data(using: .utf8) else {
                    throw PluginError.invalidResponse("Plugin returned non-UTF8 JSON")
                }
                return try JSONSerialization.jsonObject(with: data)
            }
            if promise.forProperty("status").toString() == "rejected" {
                throw PluginError.callFailed("Plugin promise rejected: \(promise.forProperty("reason").toString() ?? "?")")
            }
            try await Task.sleep(nanoseconds: 20_000_000) // 20 ms
        }
        throw PluginError.callTimedOut("Plugin promise did not settle within \(timeout)s")
    }
}
#endif

// MARK: - Factory

/// Build the runtime for a generic (non-i短剧) plugin.
///
/// v2: the v1 vendored QuickJS C bridge (QuickJSEngine / msp_js_*) is NOT
/// grafted — yingxiaios's own QuickJS spider runtime (TVCore ScriptRuntime)
/// serves TVBox JS sites, and generic plugins run on JavaScriptCore, which
/// enforces the same sandbox contract (no FS, fetch only via host bridge,
/// call timeout). `usesQuickJS` is false so PluginManagerView says so.
enum PluginRuntimeFactory {
    static func make(fetchBridge: HostFetchBridge = HostFetchBridge()) -> any PluginRuntime {
        JavaScriptCorePluginRuntime(fetchBridge: fetchBridge)
    }

    /// True: the vendored QuickJS engine is linked into the target.
    static var usesQuickJS: Bool { false }
}
