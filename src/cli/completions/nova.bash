# What nova itself says can come next, else files.
_nova() {
  local next
  next=$(nova --complete "${COMP_WORDS[@]:1:COMP_CWORD-1}" 2>/dev/null | cut -f 1)
  mapfile -t COMPREPLY < <(compgen -W "$next" -- "${COMP_WORDS[COMP_CWORD]}")
}
complete -o default -F _nova nova
