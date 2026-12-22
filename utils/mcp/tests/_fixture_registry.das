options gen2
options rtti

require ../registry_das.das

[export]
def main() {
    var reg : array<ToolDef>
    build_das_tools(reg)
    for (entry in reg) {
        print("tool:{entry.tool.name}\n")
    }
}
