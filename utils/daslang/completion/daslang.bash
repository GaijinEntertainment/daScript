_daslang_read_help() {
    local line re='^    (-[^ ,]+)(, (-[^ ,]+))?( <([^>]*)>)?'
    _daslang_opts=()
    _daslang_argopts=()
    _daslang_argvals=()
    while IFS= read -r line; do
        line=${line%$'\r'}
        [[ $line =~ $re ]] || continue
        _daslang_opts+=("${BASH_REMATCH[1]}")
        [[ -n ${BASH_REMATCH[3]} ]] && _daslang_opts+=("${BASH_REMATCH[3]}")
        if [[ -n ${BASH_REMATCH[5]} ]]; then
            _daslang_argopts+=("${BASH_REMATCH[1]}")
            _daslang_argvals+=("${BASH_REMATCH[5]}")
        fi
    done < <("$1" --help 2>/dev/null)
}

_daslang_complete_value() {
    case $1 in
        *'|'*) COMPREPLY=( $(compgen -W "${1//|/ }" -- "$2") ) ;;
        *.das_project) COMPREPLY=( $(compgen -f -X '!*.das_project' -- "$2") $(compgen -d -- "$2") ) ;;
        *path*|*file*|*output*|*root*|*script*|*.das*) COMPREPLY=( $(compgen -f -- "$2") ) ;;
        *) COMPREPLY=() ;;
    esac
}

_daslang() {
    local cur=${COMP_WORDS[COMP_CWORD]} prev=${COMP_WORDS[COMP_CWORD-1]} i
    for (( i=1; i < COMP_CWORD; i++ )); do
        if [[ ${COMP_WORDS[i]} == "--" ]]; then
            COMPREPLY=( $(compgen -f -- "$cur") )
            return
        fi
    done
    _daslang_read_help "${COMP_WORDS[0]}"
    for (( i=0; i < ${#_daslang_argopts[@]}; i++ )); do
        if [[ $prev == "${_daslang_argopts[i]}" ]]; then
            _daslang_complete_value "${_daslang_argvals[i]}" "$cur"
            return
        fi
    done
    if [[ -z $cur ]]; then
        COMPREPLY=( $(compgen -W "${_daslang_opts[*]}") $(compgen -f -X '!*.das') )
    elif [[ $cur == -* ]]; then
        COMPREPLY=( $(compgen -W "${_daslang_opts[*]}" -- "$cur") )
    else
        COMPREPLY=( $(compgen -f -X '!*.das' -- "$cur") $(compgen -d -- "$cur") )
    fi
}

complete -o filenames -F _daslang daslang daslang.exe
