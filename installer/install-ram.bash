# shellcheck shell=bash
# installer/install-ram.bash: this computer's bad memory, carried into the new
# system. Sourced by nova-install, never run.
#
# An earlier Nova on this computer that kept bad memory out of use (nova patch
# ram) left the list in the firmware, which wiping the disk does not touch: a
# variable of Nova's own, memmap= options a line (src/patch/bin/nova-patch-ram
# reads and writes it). The new system's own nova-patch-apply makes the
# memory patch from it, in the new system, before its boot entries are built,
# so its first start already keeps that memory out of use. A portable install
# takes no patches: it starts other computers.

INSTALL_RAM_VAR=NovaBadMemory-0757137a-3a33-42ca-a5e5-37c9e5a351b3

# How many bad spots the firmware's list holds: memmap=<KiB>K$0x<address>
# lines, as Nova writes them. 0 for none, or for anything else.
bad_memory_spots() {
  local file=$EFI/efivars/$INSTALL_RAM_VAR text line count=0
  [[ -r $file ]] || { echo 0; return 0; }
  text=$(tail -c +5 -- "$file" 2>/dev/null | tr -d '\0') || text=''
  while IFS= read -r line; do
    [[ -n $line ]] || continue
    if [[ ! $line =~ ^memmap=[1-9][0-9]{0,8}K\$0x[0-9a-f]{1,12}$ ]]; then
      echo 0
      return 0
    fi
    count=$((count + 1))
  done <<<"$text"
  echo "$count"
}

# Called by install_bootloader, before limine-update builds the entries.
keep_bad_memory() {
  local count
  ((!PORTABLE)) || return 0
  count=$(bad_memory_spots)
  ((count)) || return 0
  if in_target /usr/lib/nova/nova-patch-apply ram-restore; then
    if ((count == 1)); then
      info "This computer has 1 bad memory spot; Nova keeps it out of use"
    else
      info "This computer has $count bad memory spots; Nova keeps them out of use"
    fi
  else
    warn "Could not carry this computer's bad memory over; the log says why."
  fi
}
