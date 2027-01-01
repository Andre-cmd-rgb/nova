# What nova itself says can come next, else files.
function __nova_next
    set -l next (nova --complete (commandline -opc)[2..-1] 2>/dev/null)
    if set -q next[1]
        printf '%s\n' $next
    else
        __fish_complete_path (commandline -ct)
    end
end
complete -c nova -f -a '(__nova_next)'
