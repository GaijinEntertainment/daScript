Internal dispatch used by new_debugger_thread. Clones the capture into a detached
debugger worker context and invokes it once the debugger context is ready. Use
new_debugger_thread rather than calling this type-erased native entry directly.
