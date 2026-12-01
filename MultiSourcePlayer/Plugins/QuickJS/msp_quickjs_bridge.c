// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
//
// C bridge between Swift and vendored QuickJS. See msp_quickjs_bridge.h.

#include "msp_quickjs_bridge.h"

#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "quickjs.h"

#define MSP_JS_MEMORY_LIMIT (16u * 1024u * 1024u)
#define MSP_JS_MAX_STACK_SIZE (256u * 1024u)
#define MSP_JS_CALL_TIMEOUT_MS 5000

struct MSPJSRuntime {
    JSRuntime *rt;
    JSContext *ctx;
    int64_t deadline_ms; /* monotonic clock; 0 = no deadline */
};

static int64_t msp_now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static int msp_interrupt_handler(JSRuntime *rt, void *opaque) {
    (void)rt;
    MSPJSRuntime *msp = (MSPJSRuntime *)opaque;
    if (msp->deadline_ms == 0) return 0;
    return msp_now_ms() > msp->deadline_ms ? 1 : 0;
}

static char *msp_strdup(const char *s) {
    if (!s) return NULL;
    size_t n = strlen(s) + 1;
    char *out = (char *)malloc(n);
    if (out) memcpy(out, s, n);
    return out;
}

/* Turn a pending JS exception into a malloc'd message string. */
static char *msp_take_exception(JSContext *ctx) {
    JSValue exc = JS_GetException(ctx);
    const char *cstr = JS_ToCString(ctx, exc);
    char *msg = msp_strdup(cstr ? cstr : "Unknown JavaScript error");
    if (cstr) JS_FreeCString(ctx, cstr);
    JS_FreeValue(ctx, exc);
    return msg;
}

MSPJSRuntime *msp_js_create(void) {
    MSPJSRuntime *msp = (MSPJSRuntime *)calloc(1, sizeof(*msp));
    if (!msp) return NULL;
    msp->rt = JS_NewRuntime();
    if (!msp->rt) { free(msp); return NULL; }
    JS_SetMemoryLimit(msp->rt, MSP_JS_MEMORY_LIMIT);
    JS_SetMaxStackSize(msp->rt, MSP_JS_MAX_STACK_SIZE);
    JS_SetInterruptHandler(msp->rt, msp_interrupt_handler, msp);
    msp->ctx = JS_NewContext(msp->rt);
    if (!msp->ctx) { JS_FreeRuntime(msp->rt); free(msp); return NULL; }
    return msp;
}

void msp_js_destroy(MSPJSRuntime *rt) {
    if (!rt) return;
    if (rt->ctx) JS_FreeContext(rt->ctx);
    if (rt->rt) JS_FreeRuntime(rt->rt);
    free(rt);
}

int msp_js_load_script(MSPJSRuntime *rt, const char *script, size_t script_len,
                       char **error_out) {
    if (!rt || !script) {
        if (error_out) *error_out = msp_strdup("Invalid runtime or script");
        return -1;
    }
    rt->deadline_ms = msp_now_ms() + MSP_JS_CALL_TIMEOUT_MS;
    JSValue val = JS_Eval(rt->ctx, script, script_len, "<plugin>",
                          JS_EVAL_TYPE_GLOBAL);
    rt->deadline_ms = 0;
    if (JS_IsException(val)) {
        if (error_out) *error_out = msp_take_exception(rt->ctx);
        JS_FreeValue(rt->ctx, val);
        return -1;
    }
    JS_FreeValue(rt->ctx, val);
    return 0;
}

char *msp_js_call(MSPJSRuntime *rt, const char *func_name,
                  const char *json_args, char **error_out) {
    if (!rt || !func_name) {
        if (error_out) *error_out = msp_strdup("Invalid runtime or function name");
        return NULL;
    }
    JSContext *ctx = rt->ctx;
    JSValue global = JS_GetGlobalObject(ctx);
    JSValue func = JS_GetPropertyStr(ctx, global, func_name);
    if (!JS_IsFunction(ctx, func)) {
        if (error_out) *error_out = msp_strdup("Plugin function not found");
        JS_FreeValue(ctx, func);
        JS_FreeValue(ctx, global);
        return NULL;
    }
    /* Arguments: Swift encodes them as a JSON array (see
     * PluginRuntime.callJSON), so a JSON array is spread positionally:
     * search("x") is called as fn("x"), list("a", 1) as fn("a", 1).
     * A non-array JSON value is passed as the single argument. */
    JSValue args_val = JS_UNDEFINED;
    JSValue argv[16];
    int argc = 0;
    if (json_args) {
        args_val = JS_ParseJSON(ctx, json_args, strlen(json_args), "<args>");
        if (JS_IsException(args_val)) {
            if (error_out) *error_out = msp_take_exception(ctx);
            JS_FreeValue(ctx, func);
            JS_FreeValue(ctx, global);
            return NULL;
        }
        if (JS_IsArray(ctx, args_val)) {
            JSValue len_val = JS_GetPropertyStr(ctx, args_val, "length");
            int32_t len = 0;
            if (!JS_IsException(len_val)) JS_ToInt32(ctx, &len, len_val);
            JS_FreeValue(ctx, len_val);
            if (len < 0) len = 0;
            if (len > 16) len = 16;
            for (int32_t i = 0; i < len; i++) {
                argv[i] = JS_GetPropertyUint32(ctx, args_val, (uint32_t)i);
            }
            argc = (int)len;
        } else {
            argv[0] = args_val;
            argc = 1;
            args_val = JS_UNDEFINED; /* ownership moved to argv[0] */
        }
    }
    rt->deadline_ms = msp_now_ms() + MSP_JS_CALL_TIMEOUT_MS;
    JSValue result = JS_Call(ctx, func, global, argc, argv);
    for (int i = 0; i < argc; i++) JS_FreeValue(ctx, argv[i]);
    if (!JS_IsException(args_val)) JS_FreeValue(ctx, args_val);
    JS_FreeValue(ctx, func);
    JS_FreeValue(ctx, global);
    if (JS_IsException(result)) {
        rt->deadline_ms = 0;
        if (error_out) *error_out = msp_take_exception(ctx);
        JS_FreeValue(ctx, result);
        return NULL;
    }
    /* Plugin functions are async (see Plugins/plugin-api.d.ts), so the
     * result is usually a Promise. JS_PromiseState returns -1 for a
     * plain value and >= 0 for a promise — including one that is
     * already fulfilled, which happens when an async function returns
     * without awaiting anything. Drain QuickJS's job queue while it
     * is pending, bounded by the same 5 s deadline; a plugin that
     * never settles (e.g. awaits a fetch that does not exist here)
     * times out instead of hanging the host. Then unwrap the promise
     * to its settled value (or its rejection reason). */
    if (JS_PromiseState(ctx, result) != (JSPromiseStateEnum)-1) {
        while (JS_PromiseState(ctx, result) == JS_PROMISE_PENDING) {
            if (msp_now_ms() > rt->deadline_ms) {
                JS_FreeValue(ctx, result);
                rt->deadline_ms = 0;
                if (error_out) *error_out = msp_strdup("Plugin call timed out (promise never settled)");
                return NULL;
            }
            JSContext *job_ctx = NULL;
            int rc = JS_ExecutePendingJob(rt->rt, &job_ctx);
            if (rc < 0) {
                JS_FreeValue(ctx, result);
                rt->deadline_ms = 0;
                if (error_out) *error_out = msp_take_exception(job_ctx ? job_ctx : ctx);
                return NULL;
            }
            if (rc == 0) break; /* no jobs left; promise cannot settle */
        }
        if (JS_PromiseState(ctx, result) == JS_PROMISE_PENDING) {
            JS_FreeValue(ctx, result);
            rt->deadline_ms = 0;
            if (error_out) *error_out = msp_strdup("Plugin call timed out (promise never settled)");
            return NULL;
        }
        JSPromiseStateEnum state = JS_PromiseState(ctx, result);
        JSValue settled = JS_PromiseResult(ctx, result);
        JS_FreeValue(ctx, result);
        result = settled;
        if (state == JS_PROMISE_REJECTED) {
            /* The settled value of a rejected promise IS the reason. */
            const char *cstr = JS_ToCString(ctx, result);
            if (error_out) *error_out = msp_strdup(cstr ? cstr : "Plugin promise rejected");
            if (cstr) JS_FreeCString(ctx, cstr);
            JS_FreeValue(ctx, result);
            rt->deadline_ms = 0;
            return NULL;
        }
    }
    rt->deadline_ms = 0;
    /* Serialise the result to JSON so Swift can decode it with Codable. */
    JSValue json = JS_JSONStringify(ctx, result, JS_UNDEFINED, JS_UNDEFINED);
    JS_FreeValue(ctx, result);
    if (JS_IsException(json)) {
        if (error_out) *error_out = msp_take_exception(ctx);
        JS_FreeValue(ctx, json);
        return NULL;
    }
    const char *cstr = JS_ToCString(ctx, json);
    char *out = msp_strdup(cstr ? cstr : "null");
    if (cstr) JS_FreeCString(ctx, cstr);
    JS_FreeValue(ctx, json);
    return out;
}

void msp_js_free_string(char *str) {
    free(str);
}

int msp_js_has_function(MSPJSRuntime *rt, const char *func_name) {
    if (!rt || !func_name) return 0;
    JSContext *ctx = rt->ctx;
    JSValue global = JS_GetGlobalObject(ctx);
    JSValue func = JS_GetPropertyStr(ctx, global, func_name);
    int ok = JS_IsFunction(ctx, func);
    JS_FreeValue(ctx, func);
    JS_FreeValue(ctx, global);
    return ok;
}
