options gen2
options log_compile_dag

require test_compile_dag_base
require test_compile_dag_by_path

[export]
def main() {
    verify(compile_dag_by_path() == compile_dag_base())
}
