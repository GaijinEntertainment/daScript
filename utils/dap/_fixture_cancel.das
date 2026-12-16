options gen2

require daslib/jobque_boost

[export]
def main() {
    new_debugger_thread() @() {
        panic("cancelled debugger worker ran")
    }
    print("DAP_CANCEL_READY\n")
}
