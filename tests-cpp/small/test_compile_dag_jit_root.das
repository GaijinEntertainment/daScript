options gen2
options log_compile_dag

require test_compile_dag_leaf

[deadlock_leaf_probe]
def probed() {
    pass
}

[export]
def main() {
    probed()
}
