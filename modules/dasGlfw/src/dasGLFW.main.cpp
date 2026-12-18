#include "daScript/misc/platform.h"
#include "daScript/ast/ast.h"
#include "daScript/ast/ast_interop.h"
#include "daScript/ast/ast_handle.h"
#include "dasGLFW.h"
#include "need_dasGLFW.h"
#include "aot_dasGLFW.h"

#include <atomic>

#if defined(_WIN32)
// Win32 native handles are available on every Windows toolchain (MSVC,
// clang-cl, clang-mingw, gcc-mingw).

#define GLFW_EXPOSE_NATIVE_WIN32
#include <GLFW/glfw3native.h>

namespace das {
    void * DAS_glfwGetNativeWindow(GLFWwindow* window) {
        auto wnd = glfwGetWin32Window(window);
        return (void *) wnd;
    }

    void * DAS_glfwGetNativeDisplay() { return nullptr; }
}

#elif __APPLE__

#define GLFW_EXPOSE_NATIVE_COCOA
#include <GLFW/glfw3native.h>

namespace das {
    void * DAS_glfwGetNativeWindow(GLFWwindow* window) {
        auto wnd = glfwGetCocoaWindow(window);
        return (void *) wnd;
    }

    void * DAS_glfwGetNativeDisplay() { return nullptr; }

}

#elif defined(__linux__)

// forward declaration only, cause allowing native headers breaks compilation here
typedef long Window;
extern "C" GLFWAPI Window glfwGetX11Window(GLFWwindow* window);
typedef long Display;
extern "C" GLFWAPI Display* glfwGetX11Display(void);

namespace das {
    void * DAS_glfwGetNativeWindow(GLFWwindow* window) {
        auto wnd = glfwGetX11Window(window);
        return (void *) wnd;
    }

    void * DAS_glfwGetNativeDisplay() {
        auto wnd = glfwGetX11Display();
        return (void *) wnd;
    }
}


#else
namespace das {
    void * DAS_glfwGetNativeWindow(GLFWwindow* window) {
        return nullptr;
    }
    void * DAS_glfwGetNativeDisplay() { return nullptr; }
}

#endif

// glfwInitVulkanLoader hands GLFW the Vulkan loader's vkGetInstanceProcAddr so GLFW
// does not have to discover the loader itself — needed on macOS where the Homebrew
// loader is off GLFW's default dlopen search path. glfw3.h guards its prototype
// behind VK_VERSION_1_0 (i.e. needs vulkan.h, which this module does not include),
// so forward-declare it with an ABI-compatible loader type and bind a void* shim.
// emscripten's GLFW (library_glfw.js) provides no Vulkan loader, and the web
// target has no Vulkan — leave glfwInitVulkanLoader unbound there. Unlike the
// 11 stubbed GLFW gaps (src/glfw_emscripten_stubs.c), no web-reachable .das
// references it (dasVulkan is not in the web build), so skip-on-web stays safe.
#ifndef __EMSCRIPTEN__
extern "C" {
    typedef void * (* DAS_vkGetInstanceProcAddr)(void * instance, const char * name);
    GLFWAPI void glfwInitVulkanLoader(DAS_vkGetInstanceProcAddr loader);
}

namespace das {
    void DAS_glfwInitVulkanLoader(void * loader) {
        glfwInitVulkanLoader((DAS_vkGetInstanceProcAddr) loader);
    }
}
#endif

// Canvas CSS (on-page displayed) size + devicePixelRatio. Web only; desktop returns 0 / 1.0.
// Lets the imgui harness size the GLFW window to the real canvas box so the UI fills it at
// native scale + DPR, instead of a fixed backing store the page magnifies via CSS.
// Scalar returns (no out-pointers) so there's no MEMORY64 BigInt-pointer marshalling in EM_JS.
#ifdef __EMSCRIPTEN__
#include <emscripten.h>
#include "glfw_emscripten_touch.h"
namespace das {
    int DAS_glfwTouchCount() { return (int) das_glfw_touch_query(DAS_TOUCH_COUNT, 0); }
    int DAS_glfwTouchId(int i) { return (int) das_glfw_touch_query(DAS_TOUCH_ID, i); }
    float DAS_glfwTouchX(int i) { return (float) das_glfw_touch_query(DAS_TOUCH_X, i); }
    float DAS_glfwTouchY(int i) { return (float) das_glfw_touch_query(DAS_TOUCH_Y, i); }
    bool DAS_glfwTouchBegan(int i) { return das_glfw_touch_query(DAS_TOUCH_BEGAN, i) != 0; }
    bool DAS_glfwTouchEnded(int i) { return das_glfw_touch_query(DAS_TOUCH_ENDED, i) != 0; }
    bool DAS_glfwIsTouchDevice() { return das_glfw_is_touch_device() != 0; }
    // The CSS box the canvas can occupy = its parent's box when the page gave it one (a stage
    // below a site nav), else the document viewport (the iframe inner size on the examples page,
    // the screen when that iframe is fullscreen). NOT canvas.clientWidth: under
    // GLFW_SCALE_TO_MONITOR emscripten forces the canvas's own CSS size to the GLFW logical size,
    // so reading it back would lock the harness to the initial size and never track the box. A
    // parent that is the body is the viewport already, and a fullscreened canvas reads the
    // document (the screen), since its parent's box does not follow it there.
    EM_JS(int, DAS_glfwCanvasCssWidth, (), {
        var doc = (typeof document !== 'undefined') ? document : null;
        var c = (typeof Module !== 'undefined' && Module.canvas) || (doc && doc.getElementById('canvas'));
        var p = c && c.parentElement;
        if (doc && p && p !== doc.body && !doc.fullscreenElement && p.clientWidth > 0) return Math.round(p.clientWidth);
        var w = (doc && doc.documentElement && doc.documentElement.clientWidth)
             || ((typeof window !== 'undefined') && window.innerWidth) || 0;
        return Math.round(w);
    });
    EM_JS(int, DAS_glfwCanvasCssHeight, (), {
        var doc = (typeof document !== 'undefined') ? document : null;
        var c = (typeof Module !== 'undefined' && Module.canvas) || (doc && doc.getElementById('canvas'));
        var p = c && c.parentElement;
        if (doc && p && p !== doc.body && !doc.fullscreenElement && p.clientHeight > 0) return Math.round(p.clientHeight);
        var h = (doc && doc.documentElement && doc.documentElement.clientHeight)
             || ((typeof window !== 'undefined') && window.innerHeight) || 0;
        return Math.round(h);
    });
    EM_JS(double, DAS_glfwDevicePixelRatio, (), {
        return (typeof devicePixelRatio == 'number' && devicePixelRatio) || 1.0;
    });
    // Toggle real fullscreen for a web imgui card (mirrors desktop glfwToggleNativeFullscreen). Enter via
    // the internal Browser.requestFullscreen — GLFW overrides it (GLFW.requestFullscreen) to drive
    // onCanvasResize → GLFW.active grows to screen → windowSize cb → ImGui DisplaySize + backing =
    // screen×DPR (crisp). resizeCanvas=false so the transition uses updateCanvasDimensions (verified NOT to
    // trap the wasm). Exit via document.exitFullscreen — GLFW's own fullscreenchange listener shrinks
    // GLFW.active back (also verified trap-free), giving an in-app exit that doesn't rely on browser Escape.
    // Module.requestFullscreen is NOT in the daspkg card's EXPORTED_RUNTIME_METHODS and merely ACCESSING
    // that unexported stub aborts — so it must not be touched. Browser/GLFW are in EM_JS scope.
    EM_JS(void, DAS_glfwToggleFullscreen, (), {
        if (typeof document !== 'undefined' && document.fullscreenElement) {
            document.exitFullscreen();
        } else if (typeof Browser !== 'undefined' && typeof Browser.requestFullscreen === 'function') {
            Browser.requestFullscreen(false, false);
        } else if (typeof GLFW !== 'undefined' && typeof GLFW.requestFullscreen === 'function') {
            GLFW.requestFullscreen(false, false);
        }
    });
}
#else
namespace das {
    int DAS_glfwCanvasCssWidth() { return 0; }
    int DAS_glfwCanvasCssHeight() { return 0; }
    double DAS_glfwDevicePixelRatio() { return 1.0; }
    void DAS_glfwToggleFullscreen() {}
    int DAS_glfwTouchCount() { return 0; }
    int DAS_glfwTouchId(int) { return 0; }
    float DAS_glfwTouchX(int) { return 0.0f; }
    float DAS_glfwTouchY(int) { return 0.0f; }
    bool DAS_glfwTouchBegan(int) { return false; }
    bool DAS_glfwTouchEnded(int) { return false; }
    bool DAS_glfwIsTouchDevice() { return false; }
}
#endif

// Native (Cocoa) fullscreen via NSWindow toggleFullScreen:, reached through the objc runtime so this
// stays a plain .cpp (no ObjC++). A borderless window can't get a real macOS fullscreen Space — this is
// the proper green-button / Ctrl-Cmd-F fullscreen. Toggle returns whether it handled it; the query
// returns -1 when there's no native fullscreen state to report (non-Apple platforms, or a null native
// window) so callers fall back to a borderless window.
#if defined(__APPLE__)
#include <objc/message.h>
#include <objc/runtime.h>
namespace das {
    bool DAS_glfwToggleNativeFullscreen ( GLFWwindow* window ) {
        void * win = glfwGetCocoaWindow(window);
        if ( !win ) return false;
        // OR-in NSWindowCollectionBehaviorFullScreenPrimary (1<<7) to permit toggleFullScreen: without
        // clobbering the behavior flags GLFW already set
        unsigned long cb = ((unsigned long(*)(void*,SEL))objc_msgSend)(win, sel_registerName("collectionBehavior"));
        ((void(*)(void*,SEL,unsigned long))objc_msgSend)(win, sel_registerName("setCollectionBehavior:"), cb | (1ul<<7));
        ((void(*)(void*,SEL,void*))objc_msgSend)(win, sel_registerName("toggleFullScreen:"), nullptr);
        return true;
    }
    int DAS_glfwIsNativeFullscreen ( GLFWwindow* window ) {
        void * win = glfwGetCocoaWindow(window);
        if ( !win ) return -1;
        // NSWindowStyleMaskFullScreen (1<<14)
        unsigned long mask = ((unsigned long(*)(void*,SEL))objc_msgSend)(win, sel_registerName("styleMask"));
        return (mask & (1ul<<14)) ? 1 : 0;
    }
}
#else
namespace das {
    bool DAS_glfwToggleNativeFullscreen ( GLFWwindow* ) { return false; }
    int DAS_glfwIsNativeFullscreen ( GLFWwindow* ) { return -1; }
}
#endif


namespace das {

    void DasGlfw_KeyFunction ( GLFWwindow* window, int keyCode, int scanCode, int action, int modes ) {
        auto & cb = Module_dasGLFW::g_Callbacks[window].keyCB;
        if ( cb.context ) {
            das_invoke_lambda<void>::invoke<GLFWwindow *,int,int,int,int>(cb.context,nullptr,cb,
                window,keyCode,scanCode,action,modes);
        }
    }

    void DasGlfw_CharFunction ( GLFWwindow* window, unsigned int cp ) {
        auto & cb = Module_dasGLFW::g_Callbacks[window].charCB;
        if ( cb.context ) {
            das_invoke_lambda<void>::invoke<GLFWwindow *,unsigned int>(cb.context,nullptr,cb,
                window,cp);
        }
    }

    void DasGlfw_CursorPosFunction ( GLFWwindow* window, double x, double y ) {
        auto & cb = Module_dasGLFW::g_Callbacks[window].cursorCB;
        if ( cb.context ) {
            das_invoke_lambda<void>::invoke<GLFWwindow *,double,double>(cb.context,nullptr,cb,
                window,x,y);
        }
    }

    void DasGlfw_CursorEnterFunction ( GLFWwindow* window, int enter ) {
        auto & cb = Module_dasGLFW::g_Callbacks[window].cursorEnterCB;
        if ( cb.context ) {
            das_invoke_lambda<void>::invoke<GLFWwindow *,bool>(cb.context,nullptr,cb,
                window,enter!=0);
        }
    }

    void DasGlfw_MouseFunction ( GLFWwindow* window, int buttons, int action, int modes ) {
        auto & cb = Module_dasGLFW::g_Callbacks[window].mouseCB;
        if ( cb.context ) {
            das_invoke_lambda<void>::invoke<GLFWwindow *,int,int,int>(cb.context,nullptr,cb,
                window,buttons,action,modes);
        }
    }

    void DasGlfw_ScrollFunction ( GLFWwindow* window, double x, double y ) {
        auto & cb = Module_dasGLFW::g_Callbacks[window].scrollCB;
        if ( cb.context ) {
            das_invoke_lambda<void>::invoke<GLFWwindow *,double,double>(cb.context,nullptr,cb,
                window,x,y);
        }
    }

    void DasGlfw_SetKeyCallback ( GLFWwindow * window, TLambda<void,const GLFWwindow*,int,int,int,int> func, Context * ctx ) {
        glfwSetKeyCallback(window,DasGlfw_KeyFunction);
        Module_dasGLFW::g_Callbacks[window].keyCB = { func, ctx };
    }

    void DasGlfw_SetCharCallback ( GLFWwindow * window, TLambda<void,const GLFWwindow*,unsigned int> func, Context * ctx ) {
        glfwSetCharCallback(window,DasGlfw_CharFunction);
        Module_dasGLFW::g_Callbacks[window].charCB = { func, ctx };
    }

    void DasGlfw_SetCursorPosCallback ( GLFWwindow * window, TLambda<void,const GLFWwindow*,double,double> func, Context * ctx ) {
        glfwSetCursorPosCallback(window,DasGlfw_CursorPosFunction);
        Module_dasGLFW::g_Callbacks[window].cursorCB = { func, ctx };
    }

    void DasGlfw_SetCursorEnterCallback ( GLFWwindow * window, TLambda<void,const GLFWwindow*,bool> func, Context * ctx ) {
        glfwSetCursorEnterCallback(window,DasGlfw_CursorEnterFunction);
        Module_dasGLFW::g_Callbacks[window].cursorEnterCB = { func, ctx };
    }

    void DasGlfw_SetMouseButtonCallback ( GLFWwindow * window, TLambda<void,const GLFWwindow*,int,int,int> func, Context * ctx ) {
        glfwSetMouseButtonCallback(window,DasGlfw_MouseFunction);
        Module_dasGLFW::g_Callbacks[window].mouseCB = { func, ctx };
    }

    void DasGlfw_SetScrollCallback ( GLFWwindow * window, TLambda<void,const GLFWwindow*,double,double> func, Context * ctx ) {
        glfwSetScrollCallback(window,DasGlfw_ScrollFunction);
        Module_dasGLFW::g_Callbacks[window].scrollCB = { func, ctx };
    }

    // === Chain callbacks ===
    // Multi-listener registry alongside the legacy single-slot g_Callbacks.
    // Captures any pre-installed C-callback (e.g. ImGui_ImplGlfw) so synthetic
    // events posted via DasGlfw_Post* reach every real listener too.

    using GlfwChainEntry = GcRootLambda;

    struct GlfwChainState {
        GLFWcursorposfun                prev_cursor_pos    = nullptr;
        GLFWmousebuttonfun              prev_mouse_button  = nullptr;
        GLFWscrollfun                   prev_scroll        = nullptr;
        GLFWkeyfun                      prev_key           = nullptr;
        GLFWcharfun                     prev_char          = nullptr;
        // Per-callback install flags. ChainClear must NOT touch a slot the chain
        // never installed — otherwise it would clobber a foreign callback (e.g.
        // ImGui_ImplGlfw_KeyCallback) that was set up independently of us.
        bool                            installed_cursor_pos   = false;
        bool                            installed_mouse_button = false;
        bool                            installed_scroll       = false;
        bool                            installed_key          = false;
        bool                            installed_char         = false;
        std::vector<GlfwChainEntry>     cursor_pos_chain;
        std::vector<GlfwChainEntry>     mouse_button_chain;
        std::vector<GlfwChainEntry>     scroll_chain;
        std::vector<GlfwChainEntry>     key_chain;
        std::vector<GlfwChainEntry>     char_chain;
    };

    static thread_local das_map<void *, GlfwChainState> g_GlfwChain;

    // Breaks prev-pointer cycles left by historical install/restore interleaving
    // (chain prev -> ImGui callback -> ImGui prev -> chain dispatcher -> ...).
    static thread_local int g_ChainDispatchDepth = 0;
    struct ChainDepthGuard {
        bool blocked;
        ChainDepthGuard() : blocked(g_ChainDispatchDepth >= 4) { ++g_ChainDispatchDepth; }
        ~ChainDepthGuard() { --g_ChainDispatchDepth; }
    };

    // Every dispatch loop below re-finds the map node each step: a listener can
    // erase this window's chain mid-dispatch (glfwDestroyWindow, chain_clear),
    // so no reference into g_GlfwChain may be held across a lambda call.
    void DasGlfw_ChainCursorPosDispatch ( GLFWwindow * w, double x, double y ) {
        ChainDepthGuard depth;
        if ( depth.blocked ) return;
        {
            auto it = g_GlfwChain.find(w);
            if ( it == g_GlfwChain.end() ) return;
            if ( it->second.prev_cursor_pos ) it->second.prev_cursor_pos(w, x, y);
        }
        for ( size_t i = 0; ; ++i ) {
            auto it = g_GlfwChain.find(w);
            if ( it == g_GlfwChain.end() ) break;
            auto & chain = it->second.cursor_pos_chain;
            if ( i >= chain.size() ) break;
            Lambda lambda = chain[i];
            Context * context = chain[i].context;
            if ( context ) {
                das_invoke_lambda<void>::invoke<GLFWwindow *, double, double>(
                    context, nullptr, lambda, w, x, y);
            }
        }
    }

    void DasGlfw_ChainMouseButtonDispatch ( GLFWwindow * w, int button, int action, int mods ) {
        ChainDepthGuard depth;
        if ( depth.blocked ) return;
        {
            auto it = g_GlfwChain.find(w);
            if ( it == g_GlfwChain.end() ) return;
            if ( it->second.prev_mouse_button ) it->second.prev_mouse_button(w, button, action, mods);
        }
        for ( size_t i = 0; ; ++i ) {
            auto it = g_GlfwChain.find(w);
            if ( it == g_GlfwChain.end() ) break;
            auto & chain = it->second.mouse_button_chain;
            if ( i >= chain.size() ) break;
            Lambda lambda = chain[i];
            Context * context = chain[i].context;
            if ( context ) {
                das_invoke_lambda<void>::invoke<GLFWwindow *, int, int, int>(
                    context, nullptr, lambda, w, button, action, mods);
            }
        }
    }

    void DasGlfw_ChainScrollDispatch ( GLFWwindow * w, double xoff, double yoff ) {
        ChainDepthGuard depth;
        if ( depth.blocked ) return;
        {
            auto it = g_GlfwChain.find(w);
            if ( it == g_GlfwChain.end() ) return;
            if ( it->second.prev_scroll ) it->second.prev_scroll(w, xoff, yoff);
        }
        for ( size_t i = 0; ; ++i ) {
            auto it = g_GlfwChain.find(w);
            if ( it == g_GlfwChain.end() ) break;
            auto & chain = it->second.scroll_chain;
            if ( i >= chain.size() ) break;
            Lambda lambda = chain[i];
            Context * context = chain[i].context;
            if ( context ) {
                das_invoke_lambda<void>::invoke<GLFWwindow *, double, double>(
                    context, nullptr, lambda, w, xoff, yoff);
            }
        }
    }

    void DasGlfw_ChainKeyDispatch ( GLFWwindow * w, int key, int scancode, int action, int mods ) {
        ChainDepthGuard depth;
        if ( depth.blocked ) return;
        {
            auto it = g_GlfwChain.find(w);
            if ( it == g_GlfwChain.end() ) return;
            if ( it->second.prev_key ) it->second.prev_key(w, key, scancode, action, mods);
        }
        for ( size_t i = 0; ; ++i ) {
            auto it = g_GlfwChain.find(w);
            if ( it == g_GlfwChain.end() ) break;
            auto & chain = it->second.key_chain;
            if ( i >= chain.size() ) break;
            Lambda lambda = chain[i];
            Context * context = chain[i].context;
            if ( context ) {
                das_invoke_lambda<void>::invoke<GLFWwindow *, int, int, int, int>(
                    context, nullptr, lambda, w, key, scancode, action, mods);
            }
        }
    }

    void DasGlfw_ChainCharDispatch ( GLFWwindow * w, unsigned int codepoint ) {
        ChainDepthGuard depth;
        if ( depth.blocked ) return;
        {
            auto it = g_GlfwChain.find(w);
            if ( it == g_GlfwChain.end() ) return;
            if ( it->second.prev_char ) it->second.prev_char(w, codepoint);
        }
        for ( size_t i = 0; ; ++i ) {
            auto it = g_GlfwChain.find(w);
            if ( it == g_GlfwChain.end() ) break;
            auto & chain = it->second.char_chain;
            if ( i >= chain.size() ) break;
            Lambda lambda = chain[i];
            Context * context = chain[i].context;
            if ( context ) {
                das_invoke_lambda<void>::invoke<GLFWwindow *, unsigned int>(
                    context, nullptr, lambda, w, codepoint);
            }
        }
    }

    // === Real-input gate ===
    // GLFW-facing entries for REAL OS input, separate from the Chain*Dispatch
    // functions that DasGlfw_Post* (synthetic) call directly. This split is what
    // lets set_user_control mute real input without touching synth delivery: the
    // shared-entry design let the chain keep a stale route into a captured
    // ImGui callback after the backend detached, so real wheel events leaked
    // through the user-control lock.
    static std::atomic<bool> g_GlfwRealInputMuted{false};

    static bool g_GlfwVirtualKeys[GLFW_KEY_LAST + 1] = {};

    void DasGlfw_SetVirtualKey ( int key, bool down ) {
        if ( key >= 0 && key <= GLFW_KEY_LAST ) g_GlfwVirtualKeys[key] = down;
    }

    void DasGlfw_ClearVirtualKeys () {
        memset(g_GlfwVirtualKeys, 0, sizeof(g_GlfwVirtualKeys));
    }

    // modules/dasGlfw/ARCHITECTURE.md#virtual-keys
    int DasGlfw_GetKey ( GLFWwindow * window, int key ) {
        if ( key >= 0 && key <= GLFW_KEY_LAST && g_GlfwVirtualKeys[key] ) return GLFW_PRESS;
        return glfwGetKey(window, key);
    }

    void DasGlfw_SetRealInputMuted ( bool muted ) {
        g_GlfwRealInputMuted.store(muted, std::memory_order_relaxed);
    }

    bool DasGlfw_IsRealInputMuted () {
        return g_GlfwRealInputMuted.load(std::memory_order_relaxed);
    }

    static void DasGlfw_RealCursorPos ( GLFWwindow * w, double x, double y ) {
        if ( DasGlfw_IsRealInputMuted() ) return;
        DasGlfw_ChainCursorPosDispatch(w, x, y);
    }
    static void DasGlfw_RealMouseButton ( GLFWwindow * w, int button, int action, int mods ) {
        if ( DasGlfw_IsRealInputMuted() ) return;
        DasGlfw_ChainMouseButtonDispatch(w, button, action, mods);
    }
    static void DasGlfw_RealScroll ( GLFWwindow * w, double xoff, double yoff ) {
        if ( DasGlfw_IsRealInputMuted() ) return;
        DasGlfw_ChainScrollDispatch(w, xoff, yoff);
    }
    static void DasGlfw_RealKey ( GLFWwindow * w, int key, int scancode, int action, int mods ) {
        if ( DasGlfw_IsRealInputMuted() ) return;
        DasGlfw_ChainKeyDispatch(w, key, scancode, action, mods);
    }
    static void DasGlfw_RealChar ( GLFWwindow * w, unsigned int codepoint ) {
        if ( DasGlfw_IsRealInputMuted() ) return;
        DasGlfw_ChainCharDispatch(w, codepoint);
    }

    // Idempotent dispatcher install: always re-calls glfwSet*Callback so a
    // non-self previous is captured as the chain's "prev" (preserves whatever
    // ImGui_ImplGlfw or other backend installed). Self-reinstalls are no-ops
    // for prev; the legacy shared-entry dispatchers are also excluded so a
    // stale slot from an older install can never become its own prev.
    static void ensure_chain_cursor_pos_installed ( GLFWwindow * w ) {
        auto & st = g_GlfwChain[w];
        auto previous = glfwSetCursorPosCallback(w, DasGlfw_RealCursorPos);
        if ( previous && previous != &DasGlfw_RealCursorPos
            && previous != &DasGlfw_ChainCursorPosDispatch ) {
            st.prev_cursor_pos = previous;
        }
        st.installed_cursor_pos = true;
    }
    static void ensure_chain_mouse_button_installed ( GLFWwindow * w ) {
        auto & st = g_GlfwChain[w];
        auto previous = glfwSetMouseButtonCallback(w, DasGlfw_RealMouseButton);
        if ( previous && previous != &DasGlfw_RealMouseButton
            && previous != &DasGlfw_ChainMouseButtonDispatch ) {
            st.prev_mouse_button = previous;
        }
        st.installed_mouse_button = true;
    }
    static void ensure_chain_scroll_installed ( GLFWwindow * w ) {
        auto & st = g_GlfwChain[w];
        auto previous = glfwSetScrollCallback(w, DasGlfw_RealScroll);
        if ( previous && previous != &DasGlfw_RealScroll
            && previous != &DasGlfw_ChainScrollDispatch ) {
            st.prev_scroll = previous;
        }
        st.installed_scroll = true;
    }
    static void ensure_chain_key_installed ( GLFWwindow * w ) {
        auto & st = g_GlfwChain[w];
        auto previous = glfwSetKeyCallback(w, DasGlfw_RealKey);
        if ( previous && previous != &DasGlfw_RealKey
            && previous != &DasGlfw_ChainKeyDispatch ) {
            st.prev_key = previous;
        }
        st.installed_key = true;
    }
    static void ensure_chain_char_installed ( GLFWwindow * w ) {
        auto & st = g_GlfwChain[w];
        auto previous = glfwSetCharCallback(w, DasGlfw_RealChar);
        if ( previous && previous != &DasGlfw_RealChar
            && previous != &DasGlfw_ChainCharDispatch ) {
            st.prev_char = previous;
        }
        st.installed_char = true;
    }

    void DasGlfw_ChainAddCursorPos ( GLFWwindow * w, TLambda<void,const GLFWwindow*,double,double> func, Context * ctx ) {
        ensure_chain_cursor_pos_installed(w);
        g_GlfwChain[w].cursor_pos_chain.push_back({ func, ctx });
    }

    void DasGlfw_ChainAddMouseButton ( GLFWwindow * w, TLambda<void,const GLFWwindow*,int,int,int> func, Context * ctx ) {
        ensure_chain_mouse_button_installed(w);
        g_GlfwChain[w].mouse_button_chain.push_back({ func, ctx });
    }

    void DasGlfw_ChainAddScroll ( GLFWwindow * w, TLambda<void,const GLFWwindow*,double,double> func, Context * ctx ) {
        ensure_chain_scroll_installed(w);
        g_GlfwChain[w].scroll_chain.push_back({ func, ctx });
    }

    void DasGlfw_ChainAddKey ( GLFWwindow * w, TLambda<void,const GLFWwindow*,int,int,int,int> func, Context * ctx ) {
        ensure_chain_key_installed(w);
        g_GlfwChain[w].key_chain.push_back({ func, ctx });
    }

    void DasGlfw_ChainAddChar ( GLFWwindow * w, TLambda<void,const GLFWwindow*,unsigned int> func, Context * ctx ) {
        ensure_chain_char_installed(w);
        g_GlfwChain[w].char_chain.push_back({ func, ctx });
    }

    void DasGlfw_ChainClear ( GLFWwindow * w ) {
        auto it = g_GlfwChain.find(w);
        if ( it == g_GlfwChain.end() ) return;
        // Restore previous GLFW callbacks (e.g. ImGui_ImplGlfw's) only for the
        // slots we actually installed. Restoring an uninstalled slot would
        // overwrite a foreign callback set up independently of us with the
        // default-null prev_*, silently dropping that input.
        auto & st = it->second;
        if ( st.installed_cursor_pos   ) glfwSetCursorPosCallback   (w, st.prev_cursor_pos);
        if ( st.installed_mouse_button ) glfwSetMouseButtonCallback (w, st.prev_mouse_button);
        if ( st.installed_scroll       ) glfwSetScrollCallback      (w, st.prev_scroll);
        if ( st.installed_key          ) glfwSetKeyCallback         (w, st.prev_key);
        if ( st.installed_char         ) glfwSetCharCallback        (w, st.prev_char);
        g_GlfwChain.erase(it);
    }

    void DasGlfw_PostCursorPos ( GLFWwindow * w, double x, double y ) {
        // ImGui_ImplGlfw_UpdateMouseData re-polls glfwGetCursorPos every frame
        // on focused windows; without glfwSetCursorPos the synthetic position
        // is overwritten one frame after the chain fires. Warps the visible OS
        // cursor as a side effect — call DasGlfw_DispatchCursorPos when that's
        // unwanted (tests / interactive desktops).
        ensure_chain_cursor_pos_installed(w);
        glfwSetCursorPos(w, x, y);
        DasGlfw_ChainCursorPosDispatch(w, x, y);
    }

    void DasGlfw_DispatchCursorPos ( GLFWwindow * w, double x, double y ) {
        ensure_chain_cursor_pos_installed(w);
        DasGlfw_ChainCursorPosDispatch(w, x, y);
    }

    void DasGlfw_PostMouseButton ( GLFWwindow * w, int button, int action, int mods ) {
        ensure_chain_mouse_button_installed(w);
        DasGlfw_ChainMouseButtonDispatch(w, button, action, mods);
    }

    void DasGlfw_PostScroll ( GLFWwindow * w, double xoff, double yoff ) {
        ensure_chain_scroll_installed(w);
        DasGlfw_ChainScrollDispatch(w, xoff, yoff);
    }

    void DasGlfw_PostKey ( GLFWwindow * w, int key, int scancode, int action, int mods ) {
        ensure_chain_key_installed(w);
        DasGlfw_ChainKeyDispatch(w, key, scancode, action, mods);
    }

    void DasGlfw_PostChar ( GLFWwindow * w, unsigned int codepoint ) {
        ensure_chain_char_installed(w);
        DasGlfw_ChainCharDispatch(w, codepoint);
    }

    // THE canvas-size reconcile. On the web a "window" is faked out of two numbers that
    // nothing keeps in sync: the canvas CSS box (what the user sees, and the space the
    // browser delivers mouse events in) and the canvas backing store (what GL renders
    // into). A host page restyling the canvas — a playground frame, a fullscreened
    // example card — moves the first and never tells GLFW, so the app goes on believing
    // a size that no longer exists: ImGui lays out in stale units while clicks arrive in
    // real ones, and "fullscreen" only magnifies the old render.
    //
    // The CSS box is the only externally-true size, so make GLFW agree with it. One
    // glfwSetWindowSize moves the GLFW window size AND the backing store together, and
    // everything downstream (glfwGetFramebufferSize, ImGui's DisplaySize via its own GLFW
    // backend) then follows exactly as it does on desktop.
    //
    // It lives on glfwPollEvents because that is the one call every GLFW app makes every
    // frame, whichever way it created its window — glfw_live (games), the imgui harness,
    // or a raw glfwCreateWindow sample. Before poll, so the size is already true when the
    // app reads it this frame. Desktop keeps the plain glfwPollEvents: a real OS window
    // needs no reconciling, and DAS_glfwCanvasCssWidth returns 0 there anyway.
    void DasGlfw_PollEvents () {
#ifdef __EMSCRIPTEN__
        das_glfw_touch_poll();
        if ( GLFWwindow * window = glfwGetCurrentContext() ) {
            int cw = DAS_glfwCanvasCssWidth();
            int ch = DAS_glfwCanvasCssHeight();
            if ( cw > 0 && ch > 0 ) {
                int ww = 0, wh = 0;
                glfwGetWindowSize(window, &ww, &wh);
                if ( ww != cw || wh != ch ) {
                    glfwSetWindowSize(window, cw, ch);
                }
            }
        }
#endif
        glfwPollEvents();
    }

    void DasGlfw_DestroyWindow ( GLFWwindow * window ) {
        auto it = Module_dasGLFW::g_Callbacks.find(window);
        if ( it!=Module_dasGLFW::g_Callbacks.end() ) Module_dasGLFW::g_Callbacks.erase(it);
        DasGlfw_ChainClear(window);
        glfwDestroyWindow(window);
    }

    thread_local das_map<void *, GlswCallbacks> Module_dasGLFW::g_Callbacks;

    Module_dasGLFW::~Module_dasGLFW() {
        Module_dasGLFW::g_Callbacks = das_map<void *, GlswCallbacks>{};
        g_GlfwChain = das_map<void *, GlfwChainState>{};
        g_GlfwRealInputMuted.store(false, std::memory_order_relaxed);
        DasGlfw_ClearVirtualKeys();
    }

	void Module_dasGLFW::initMain () {
        addExtern<DAS_BIND_FUN(DasGlfw_GetKey)>(*this,lib,"glfwGetKey",
            SideEffects::worstDefault,"DasGlfw_GetKey")
            ->args({"window","key"});
        addExtern<DAS_BIND_FUN(DasGlfw_SetVirtualKey)>(*this,lib,"glfw_set_virtual_key",
            SideEffects::worstDefault,"DasGlfw_SetVirtualKey")
            ->args({"key","down"});
        addExtern<DAS_BIND_FUN(DasGlfw_ClearVirtualKeys)>(*this,lib,"glfw_clear_virtual_keys",
            SideEffects::worstDefault,"DasGlfw_ClearVirtualKeys");
        addExtern<DAS_BIND_FUN(DAS_glfwTouchCount)>(*this, lib, "glfw_touch_count",SideEffects::accessExternal, "DAS_glfwTouchCount");
        addExtern<DAS_BIND_FUN(DAS_glfwTouchId)>(*this, lib, "glfw_touch_id",SideEffects::accessExternal, "DAS_glfwTouchId")
            ->args({"index"});
        addExtern<DAS_BIND_FUN(DAS_glfwTouchX)>(*this, lib, "glfw_touch_x",SideEffects::accessExternal, "DAS_glfwTouchX")
            ->args({"index"});
        addExtern<DAS_BIND_FUN(DAS_glfwTouchY)>(*this, lib, "glfw_touch_y",SideEffects::accessExternal, "DAS_glfwTouchY")
            ->args({"index"});
        addExtern<DAS_BIND_FUN(DAS_glfwTouchBegan)>(*this, lib, "glfw_touch_began",SideEffects::accessExternal, "DAS_glfwTouchBegan")
            ->args({"index"});
        addExtern<DAS_BIND_FUN(DAS_glfwTouchEnded)>(*this, lib, "glfw_touch_ended",SideEffects::accessExternal, "DAS_glfwTouchEnded")
            ->args({"index"});
        addExtern<DAS_BIND_FUN(DAS_glfwIsTouchDevice)>(*this, lib, "glfw_is_touch_device",SideEffects::accessExternal, "DAS_glfwIsTouchDevice");
        // callbacks
        addExtern<DAS_BIND_FUN(DasGlfw_SetKeyCallback)>(*this,lib,"glfwSetKeyCallback",
            SideEffects::worstDefault,"DasGlfw_SetKeyCallback");
        addExtern<DAS_BIND_FUN(DasGlfw_SetCharCallback)>(*this,lib,"glfwSetCharCallback",
            SideEffects::worstDefault,"DasGlfw_SetCharCallback");
        addExtern<DAS_BIND_FUN(DasGlfw_SetCursorPosCallback)>(*this,lib,"glfwSetCursorPosCallback",
            SideEffects::worstDefault,"DasGlfw_SetCursorPosCallback");
        addExtern<DAS_BIND_FUN(DasGlfw_SetCursorEnterCallback)>(*this,lib,"glfwSetCursorEnterCallback",
            SideEffects::worstDefault,"DasGlfw_SetCursorEnterCallback");
        addExtern<DAS_BIND_FUN(DasGlfw_SetMouseButtonCallback)>(*this,lib,"glfwSetMouseButtonCallback",
            SideEffects::worstDefault,"DasGlfw_SetMouseButtonCallback");
        addExtern<DAS_BIND_FUN(DasGlfw_SetScrollCallback)>(*this,lib,"glfwSetScrollCallback",
            SideEffects::worstDefault,"DasGlfw_SetScrollCallback");
        addExtern<DAS_BIND_FUN(DasGlfw_DestroyWindow)>(*this,lib,"glfwDestroyWindow",
            SideEffects::worstDefault,"DasGlfw_DestroyWindow");
        addExtern<DAS_BIND_FUN(DasGlfw_PollEvents)>(*this,lib,"glfwPollEvents",
            SideEffects::worstDefault,"DasGlfw_PollEvents");
        // chain + synthetic event API
        addExtern<DAS_BIND_FUN(DasGlfw_ChainAddCursorPos)>(*this,lib,"glfw_chain_add_cursor_pos",
            SideEffects::worstDefault,"DasGlfw_ChainAddCursorPos");
        addExtern<DAS_BIND_FUN(DasGlfw_ChainAddMouseButton)>(*this,lib,"glfw_chain_add_mouse_button",
            SideEffects::worstDefault,"DasGlfw_ChainAddMouseButton");
        addExtern<DAS_BIND_FUN(DasGlfw_ChainAddScroll)>(*this,lib,"glfw_chain_add_scroll",
            SideEffects::worstDefault,"DasGlfw_ChainAddScroll");
        addExtern<DAS_BIND_FUN(DasGlfw_ChainClear)>(*this,lib,"glfw_chain_clear",
            SideEffects::worstDefault,"DasGlfw_ChainClear");
        addExtern<DAS_BIND_FUN(DasGlfw_PostCursorPos)>(*this,lib,"glfw_post_cursor_pos",
            SideEffects::worstDefault,"DasGlfw_PostCursorPos");
        addExtern<DAS_BIND_FUN(DasGlfw_DispatchCursorPos)>(*this,lib,"glfw_dispatch_cursor_pos",
            SideEffects::worstDefault,"DasGlfw_DispatchCursorPos");
        addExtern<DAS_BIND_FUN(DasGlfw_PostMouseButton)>(*this,lib,"glfw_post_mouse_button",
            SideEffects::worstDefault,"DasGlfw_PostMouseButton");
        addExtern<DAS_BIND_FUN(DasGlfw_PostScroll)>(*this,lib,"glfw_post_scroll",
            SideEffects::worstDefault,"DasGlfw_PostScroll");
        addExtern<DAS_BIND_FUN(DasGlfw_ChainAddKey)>(*this,lib,"glfw_chain_add_key",
            SideEffects::worstDefault,"DasGlfw_ChainAddKey");
        addExtern<DAS_BIND_FUN(DasGlfw_ChainAddChar)>(*this,lib,"glfw_chain_add_char",
            SideEffects::worstDefault,"DasGlfw_ChainAddChar");
        addExtern<DAS_BIND_FUN(DasGlfw_PostKey)>(*this,lib,"glfw_post_key",
            SideEffects::worstDefault,"DasGlfw_PostKey");
        addExtern<DAS_BIND_FUN(DasGlfw_PostChar)>(*this,lib,"glfw_post_char",
            SideEffects::worstDefault,"DasGlfw_PostChar");
        addExtern<DAS_BIND_FUN(DasGlfw_SetRealInputMuted)>(*this,lib,"glfw_set_real_input_muted",
            SideEffects::worstDefault,"DasGlfw_SetRealInputMuted");
        addExtern<DAS_BIND_FUN(DasGlfw_IsRealInputMuted)>(*this,lib,"glfw_is_real_input_muted",
            SideEffects::accessExternal,"DasGlfw_IsRealInputMuted");
        addExtern<DAS_BIND_FUN(DAS_glfwGetNativeWindow)>(*this, lib, "glfwGetNativeWindow",SideEffects::worstDefault, "DAS_glfwGetNativeWindow")
            ->args({"window"});
        addExtern<DAS_BIND_FUN(DAS_glfwGetNativeDisplay)>(*this, lib, "glfwGetNativeDisplay",SideEffects::worstDefault, "DAS_glfwGetNativeDisplay");
        addExtern<DAS_BIND_FUN(DAS_glfwToggleNativeFullscreen)>(*this, lib, "glfwToggleNativeFullscreen",SideEffects::worstDefault, "DAS_glfwToggleNativeFullscreen")
            ->args({"window"});
        addExtern<DAS_BIND_FUN(DAS_glfwIsNativeFullscreen)>(*this, lib, "glfwIsNativeFullscreen",SideEffects::worstDefault, "DAS_glfwIsNativeFullscreen")
            ->args({"window"});
        addExtern<DAS_BIND_FUN(DAS_glfwCanvasCssWidth)>(*this, lib, "glfw_canvas_css_width",SideEffects::accessExternal, "DAS_glfwCanvasCssWidth");
        addExtern<DAS_BIND_FUN(DAS_glfwCanvasCssHeight)>(*this, lib, "glfw_canvas_css_height",SideEffects::accessExternal, "DAS_glfwCanvasCssHeight");
        addExtern<DAS_BIND_FUN(DAS_glfwDevicePixelRatio)>(*this, lib, "glfw_device_pixel_ratio",SideEffects::accessExternal, "DAS_glfwDevicePixelRatio");
        addExtern<DAS_BIND_FUN(DAS_glfwToggleFullscreen)>(*this, lib, "glfw_toggle_fullscreen",SideEffects::worstDefault, "DAS_glfwToggleFullscreen");
#ifndef __EMSCRIPTEN__
        addExtern<DAS_BIND_FUN(DAS_glfwInitVulkanLoader)>(*this, lib, "glfwInitVulkanLoader",SideEffects::worstDefault, "DAS_glfwInitVulkanLoader")
            ->args({"loader"});
#endif
    }

	ModuleAotType Module_dasGLFW::aotRequire ( TextWriter & tw ) const {
        // add your stuff here
        tw << "#include <GLFW/glfw3.h>\n";
        tw << "#include \"../modules/dasGlfw/src/aot_dasGLFW.h\"\n";
        tw << "#include \"daScript/simulate/bind_enum.h\"\n";
        tw << "#include \"../modules/dasGlfw/src/dasGLFW.enum.decl.cast.inc\"\n";
        return ModuleAotType::cpp;
    }

}
