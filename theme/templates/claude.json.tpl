{
  "name": "Nova",
  "base": "{{ mode }}",
  "overrides": {
    "text": "{{ foreground }}",
    "inverseText": "{{ background }}",
    "subtle": "{{ muted }}",
    "inactive": "{{ muted }}",
    "inactiveShimmer": "{{ light_foreground }}",

    "claude": "{{ legible accent background 4.5 }}",
    "claudeShimmer": "{{ mix accent bright_foreground 40% }}",
    "promptBorder": "{{ muted }}",
    "promptBorderShimmer": "{{ accent }}",
    "permission": "{{ legible accent background 4.5 }}",
    "permissionShimmer": "{{ mix accent bright_foreground 40% }}",
    "suggestion": "{{ legible accent background 4.5 }}",
    "rate_limit_fill": "{{ accent }}",
    "rate_limit_empty": "{{ lighter_background }}",
    "briefLabelClaude": "{{ legible accent background 4.5 }}",
    "briefLabelYou": "{{ color6 }}",

    "planMode": "{{ color6 }}",
    "autoAccept": "{{ color5 }}",
    "bashBorder": "{{ legible orange background 4.5 }}",
    "ide": "{{ color4 }}",
    "remember": "{{ color5 }}",
    "merged": "{{ color5 }}",
    "success": "{{ color2 }}",
    "warning": "{{ color3 }}",
    "warningShimmer": "{{ mix color3 bright_foreground 40% }}",
    "error": "{{ color1 }}",

    "diffAdded": "{{ mix background green 14% }}",
    "diffAddedDimmed": "{{ mix background green 7% }}",
    "diffAddedWord": "{{ mix background green 24% }}",
    "diffRemoved": "{{ mix background red 14% }}",
    "diffRemovedDimmed": "{{ mix background red 7% }}",
    "diffRemovedWord": "{{ mix background red 24% }}",

    "userMessageBackground": "{{ lighter_background }}",
    "userMessageBackgroundHover": "{{ mix lighter_background foreground 6% }}",
    "bashMessageBackgroundColor": "{{ lighter_background }}",
    "memoryBackgroundColor": "{{ lighter_background }}",
    "selectionBg": "{{ legible (legible selection_background foreground 5) muted 3.3 }}"
  }
}
