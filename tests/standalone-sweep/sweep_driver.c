#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#if defined(_WIN32)
#include <io.h>
#define sweep_write_stderr(s, n) _write(2, s, (unsigned)(n))
#else
#include <unistd.h>
#define sweep_write_stderr(s, n) write(2, s, n)
#endif

#include "sweep_contexts.h"

static int sweep_total = 0;
static int sweep_failed = 0;
static const char * volatile sweep_current = "(no context)";

static void sweep_write_from_handler ( const char * s ) {
    size_t n = 0;
    while ( s[n] ) ++n;
    (void)!sweep_write_stderr(s, n);
}

static void sweep_crashed ( int sig ) {
    sweep_write_from_handler(sig == SIGSEGV ? "CRASH (SIGSEGV) in " : "CRASH (SIGABRT) in ");
    sweep_write_from_handler(sweep_current);
    sweep_write_from_handler("\n");
    _Exit(2);
}

#define RUN(P)                                              \
    do {                                                    \
        ++sweep_total;                                      \
        sweep_current = #P;                                 \
        P##_ctx * ctx = P##_create();                       \
        if (ctx) {                                          \
            P##_destroy(ctx);                               \
        } else {                                            \
            ++sweep_failed;                                 \
            printf("FAIL %s: %s\n", #P, P##_last_error(0)); \
        }                                                   \
    } while (0)

#define HOLD(P) sweep_current = #P " (anchor)"; P##_ctx * anchor = P##_create()
#define DROP(P) sweep_current = #P " (anchor release)"; if (anchor) P##_destroy(anchor)

int main ( void ) {
    setvbuf(stdout, NULL, _IONBF, 0);
    signal(SIGSEGV, sweep_crashed);
    signal(SIGABRT, sweep_crashed);
    SWEEP_ANCHOR(HOLD);
    SWEEP_CONTEXTS(RUN)
    SWEEP_ANCHOR(DROP);
    sweep_current = "(shutdown)";
    printf("standalone sweep (C++): %d contexts, %d failed\n", sweep_total, sweep_failed);
    return sweep_failed ? 1 : 0;
}
