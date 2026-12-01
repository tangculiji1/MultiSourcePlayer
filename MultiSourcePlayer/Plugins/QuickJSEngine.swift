// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
//
// Swift side of the QuickJS plugin sandbox. One QuickJSEngine owns one
// C runtime (one plugin script). It never gives JS network, file or
// timer access: the C bridge links QuickJS core only, without
// quickjs-libc, and every call is bounded by a 16 MiB memory limit and
// a 5 s interrupt deadline (see msp_quickjs_bridge.c).

import Foundation

/// Errors raised by the plugin sandbox (and by the Swift runtimes).
/// This is the single `PluginError` definition for the whole target:
/// the C-backed engine and the Swift runtimes share it, so a plugin
/// failure means the same thing whichever runtime raised it.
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

/// One sandboxed QuickJS instance, running one plugin script.
final class QuickJSEngine {
    private var runtime: OpaquePointer?

    init() throws {
        guard let rt = msp_js_create() else { throw PluginError.runtimeNotAvailable("插件沙箱无法创建") }
        self.runtime = rt
    }

    deinit {
        if let rt = runtime { msp_js_destroy(rt) }
    }

    /// Load (evaluate) a plugin's main.js. Throws with the JS error message.
    func load(script: String) throws {
        var errorPtr: UnsafeMutablePointer<CChar>?
        let rc = script.withCString { cstr in
            msp_js_load_script(runtime, cstr, script.utf8.count, &errorPtr)
        }
        if rc != 0 {
            let message = takeError(&errorPtr)
            throw PluginError.loadFailed(message)
        }
    }

    /// Call a global function with one JSON-encoded argument, and return
    /// the result as raw JSON text. Throws if the function is missing,
    /// throws, times out (5 s) or runs out of memory.
    func call(_ function: String, jsonArgument: String = "null") throws -> String {
        var errorPtr: UnsafeMutablePointer<CChar>?
        var resultPtr: UnsafeMutablePointer<CChar>?
        function.withCString { fn in
            jsonArgument.withCString { arg in
                resultPtr = msp_js_call(runtime, fn, arg, &errorPtr)
            }
        }
        guard let resultPtr else {
            throw PluginError.callFailed(takeError(&errorPtr))
        }
        defer { msp_js_free_string(resultPtr) }
        return String(cString: resultPtr)
    }

    /// Call a function and decode its JSON result as `T`.
    func call<T: Decodable>(_ function: String, jsonArgument: String = "null") throws -> T {
        let json = try call(function, jsonArgument: jsonArgument)
        guard let data = json.data(using: .utf8) else {
            throw PluginError.badJSON("结果不是 UTF-8 文本")
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw PluginError.badJSON("\(error.localizedDescription)（原始返回：\(json.prefix(200))）")
        }
    }

    /// Does the plugin define a global function with this name?
    /// Pure probe: reads the global object, never calls the function.
    func hasFunction(_ function: String) -> Bool {
        function.withCString { msp_js_has_function(runtime, $0) != 0 }
    }

    private func takeError(_ ptr: inout UnsafeMutablePointer<CChar>?) -> String {
        guard let p = ptr else { return "未知错误" }
        defer { msp_js_free_string(p) }
        return String(cString: p)
    }
}
