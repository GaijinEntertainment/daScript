options gen2
options indenting = 4

require daslib/rtti
require daslib/ast

def compile_with(target, project, tag : string) {
    var inscope access <- make_file_access(project)
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.module_cache = true
            cop.log_module_compile_time = true
            compile_file(target, access, unsafe(addr(mg)), cop) $(ok; program; issues) {
                print("{issues}\n")
                print("{tag} {ok && program != null ? "COMPILED" : "FAILED"}\n")
            }
        }
    }
}

//! compiles the file named after `--` twice, under one cache key:
//! an access that allows every require, then the project named next
[export]
def main {
    let args <- get_command_line_arguments()
    let sep = find_index(args, "--")
    if (sep < 0 || sep + 2 >= length(args)) {
        print("USAGE: mc_hidden_require_drv.das -- <file.das> <project>\n")
        return
    }
    compile_with(args[sep + 1], "", "MC_HR_ALLOW")
    compile_with(args[sep + 1], args[sep + 2], "MC_HR_DENY")
}
