options gen2

require test_compile_dag_twin/just_in_time

[export]
def main() {
    assert(compile_dag_twin() == 2)
}
