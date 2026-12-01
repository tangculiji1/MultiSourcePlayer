// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
//
// Small C bridge between Swift and the vendored QuickJS engine
// (Plugins/QuickJS/quickjs.c, MIT, Fabrice Bellard).
// All JSValue handling stays in C: Swift only ever sees opaque pointers
// and malloc'd UTF-8 strings, which it frees with msp_js_free_string().
//
// Sandbox, by construction:
//  * quickjs-libc is NOT linked, so JS has no file, process, timer or
//    socket API at all. The only way a plugin touches the network is
//    through the host: Swift fetches a URL the plugin asked for and
//    hands the text back to the plugin for parsing.
//  * 16 MiB memory limit, 256 KiB stack, 5 s interrupt deadline per call.

#ifndef MSP_QUICKJS_BRIDGE_H
#define MSP_QUICKJS_BRIDGE_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct MSPJSRuntime MSPJSRuntime;

/// Create one sandboxed QuickJS runtime + context. Returns NULL on failure.
MSPJSRuntime *msp_js_create(void);

/// Free the runtime and its context.
void msp_js_destroy(MSPJSRuntime *rt);

/// Evaluate a plugin script (global code) in the runtime.
/// Returns 0 on success. On failure returns -1 and, when error_out is
/// non-NULL, sets *error_out to a malloc'd UTF-8 message (free with
/// msp_js_free_string()).
int msp_js_load_script(MSPJSRuntime *rt, const char *script, size_t script_len,
                       char **error_out);

/// Call a global function by name with JSON-encoded arguments.
/// json_args is a JSON array (e.g. "[\"big\", 1]") whose elements are
/// spread as the function's positional arguments; a non-array JSON
/// value is passed as the single argument. Plugin functions are
/// usually async (see Plugins/plugin-api.d.ts): if the call returns a
/// Promise, the bridge drains QuickJS's job queue until it settles
/// (bounded by the 5 s interrupt deadline) and returns the settled
/// value. Returns a malloc'd UTF-8 JSON string of the result (free
/// with msp_js_free_string()), or NULL on failure — including a
/// rejected promise, whose reason becomes the error — with
/// *error_out set as above. If the function does not exist, that is
/// an error.
char *msp_js_call(MSPJSRuntime *rt, const char *func_name,
                  const char *json_args, char **error_out);

/// Free a string returned by msp_js_call / *error_out.
void msp_js_free_string(char *str);

/// Returns 1 if the runtime's global object has a function with this name.
int msp_js_has_function(MSPJSRuntime *rt, const char *func_name);

#ifdef __cplusplus
}
#endif

#endif /* MSP_QUICKJS_BRIDGE_H */
