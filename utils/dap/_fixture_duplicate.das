options gen2

require daslib/jobque_boost

[export]
def main() {
    new_debugger_thread() @() {
    }
    new_debugger_thread() @() {
    }
}
