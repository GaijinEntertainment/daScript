function __daslang_register
    set -l bin (command -s daslang; or command -s daslang.exe)
    test -n "$bin[1]"; or return
    for line in ($bin[1] --help 2>/dev/null)
        set line (string trim -r -c \r -- $line)
        set -l names (string replace -r -f '^    (-[^ ,]+).*' '$1' -- $line)
        test -n "$names"; or continue
        set -a names (string replace -r -f '^    -[^ ,]+, (-[^ ,]+).*' '$1' -- $line)
        set -l ph (string replace -r -f '^    -[^ ,]+(?:, -[^ ,]+)? <([^>]*)>.*' '$1' -- $line)
        set -l desc (string replace -r '^    -[^ ,]+(?:, -[^ ,]+)?(?: <[^>]*>)? *' '' -- $line)
        set -l value
        switch "$ph"
            case ''
            case '*|*'
                set value -x -a (string join ' ' (string split '|' -- $ph))
            case '*.das_project'
                set value -x -k -a '(__fish_complete_suffix .das_project)'
            case '*path*' '*file*' '*output*' '*root*' '*script*' '*.das*'
                set value -r -F
            case '*'
                set value -x
        end
        for name in $names
            test "$name" = '--'; and continue
            set -l flag
            if string match -q -- '--?*' $name
                set flag -l (string sub -s 3 -- $name)
            else if string match -q -- '-?*' $name
                set flag -o (string sub -s 2 -- $name)
            else
                continue
            end
            complete -c daslang $flag -d "$desc" $value
            complete -c daslang.exe $flag -d "$desc" $value
            set -ga __daslang_options "$name"\t"$desc"
        end
    end
end

function __daslang_positional
    set -l token (commandline -ct)
    if test -z "$token"
        printf '%s\n' $__daslang_options
        set -l scripts *.das
        printf '%s\n' $scripts
    else
        set -l found $token*.das $token*/
        printf '%s\n' $found
    end
end

set -g __daslang_options
__daslang_register
functions -e __daslang_register
for cmd in daslang daslang.exe
    complete -c $cmd -f -n 'not contains -- -- (commandline -opc)' -a '(__daslang_positional)'
    complete -c $cmd -F -n 'contains -- -- (commandline -opc)'
end
