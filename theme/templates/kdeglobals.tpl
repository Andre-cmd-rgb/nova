# KDE's colours and controls, read in Nova's session only. [$i] locks a group or
# a key, so that it wins over Plasma's own ~/.config/kdeglobals.
[General]
Name=Nova
ColorScheme[$i]=Nova

[Colors:Window][$i]
BackgroundNormal={{ background }}
BackgroundAlternate={{ mix background foreground 4% }}
DecorationFocus={{ accent }}
DecorationHover={{ accent }}
ForegroundNormal={{ foreground }}
ForegroundInactive={{ legible light_foreground background 4.5 }}
ForegroundActive={{ legible accent background 4.5 }}
ForegroundLink={{ legible accent background 4.5 }}
ForegroundVisited={{ legible magenta background 4.5 }}
ForegroundNegative={{ legible red background 4.5 }}
ForegroundNeutral={{ legible yellow background 4.5 }}
ForegroundPositive={{ legible green background 4.5 }}

[Colors:View][$i]
BackgroundNormal={{ background }}
BackgroundAlternate={{ mix background foreground 4% }}
DecorationFocus={{ accent }}
DecorationHover={{ accent }}
ForegroundNormal={{ foreground }}
ForegroundInactive={{ legible light_foreground background 4.5 }}
ForegroundActive={{ legible accent background 4.5 }}
ForegroundLink={{ legible accent background 4.5 }}
ForegroundVisited={{ legible magenta background 4.5 }}
ForegroundNegative={{ legible red background 4.5 }}
ForegroundNeutral={{ legible yellow background 4.5 }}
ForegroundPositive={{ legible green background 4.5 }}

[Colors:Button][$i]
BackgroundNormal={{ mix background foreground 8% }}
BackgroundAlternate={{ mix background accent 30% }}
DecorationFocus={{ accent }}
DecorationHover={{ accent }}
ForegroundNormal={{ foreground }}
ForegroundInactive={{ legible light_foreground background 4.5 }}
ForegroundActive={{ legible accent background 4.5 }}
ForegroundLink={{ legible accent background 4.5 }}
ForegroundVisited={{ legible magenta background 4.5 }}
ForegroundNegative={{ legible red background 4.5 }}
ForegroundNeutral={{ legible yellow background 4.5 }}
ForegroundPositive={{ legible green background 4.5 }}

[Colors:Selection][$i]
BackgroundNormal={{ accent }}
BackgroundAlternate={{ mix background accent 30% }}
DecorationFocus={{ accent }}
DecorationHover={{ accent }}
ForegroundNormal={{ legible background accent 4.5 }}
ForegroundInactive={{ legible background accent 4.5 }}
ForegroundActive={{ legible background accent 4.5 }}
ForegroundLink={{ legible background accent 4.5 }}
ForegroundVisited={{ legible background accent 4.5 }}
ForegroundNegative={{ legible background accent 4.5 }}
ForegroundNeutral={{ legible background accent 4.5 }}
ForegroundPositive={{ legible background accent 4.5 }}

[Colors:Tooltip][$i]
BackgroundNormal={{ mix background foreground 4% }}
BackgroundAlternate={{ background }}
DecorationFocus={{ accent }}
DecorationHover={{ accent }}
ForegroundNormal={{ foreground }}
ForegroundInactive={{ legible light_foreground background 4.5 }}
ForegroundActive={{ legible accent background 4.5 }}
ForegroundLink={{ legible accent background 4.5 }}
ForegroundVisited={{ legible magenta background 4.5 }}
ForegroundNegative={{ legible red background 4.5 }}
ForegroundNeutral={{ legible yellow background 4.5 }}
ForegroundPositive={{ legible green background 4.5 }}

[Colors:Complementary][$i]
BackgroundNormal={{ dark_background }}
BackgroundAlternate={{ mix background foreground 4% }}
DecorationFocus={{ accent }}
DecorationHover={{ accent }}
ForegroundNormal={{ foreground }}
ForegroundInactive={{ legible light_foreground background 4.5 }}
ForegroundActive={{ legible accent background 4.5 }}
ForegroundLink={{ legible accent background 4.5 }}
ForegroundVisited={{ legible magenta background 4.5 }}
ForegroundNegative={{ legible red background 4.5 }}
ForegroundNeutral={{ legible yellow background 4.5 }}
ForegroundPositive={{ legible green background 4.5 }}

[Colors:Header][$i]
BackgroundNormal={{ background }}
BackgroundAlternate={{ mix background foreground 4% }}
DecorationFocus={{ accent }}
DecorationHover={{ accent }}
ForegroundNormal={{ foreground }}
ForegroundInactive={{ legible light_foreground background 4.5 }}
ForegroundActive={{ legible accent background 4.5 }}
ForegroundLink={{ legible accent background 4.5 }}
ForegroundVisited={{ legible magenta background 4.5 }}
ForegroundNegative={{ legible red background 4.5 }}
ForegroundNeutral={{ legible yellow background 4.5 }}
ForegroundPositive={{ legible green background 4.5 }}

[Colors:Header][Inactive][$i]
BackgroundNormal={{ background }}
BackgroundAlternate={{ mix background foreground 4% }}
DecorationFocus={{ accent }}
DecorationHover={{ accent }}
ForegroundNormal={{ foreground }}
ForegroundInactive={{ legible light_foreground background 4.5 }}
ForegroundActive={{ legible accent background 4.5 }}
ForegroundLink={{ legible accent background 4.5 }}
ForegroundVisited={{ legible magenta background 4.5 }}
ForegroundNegative={{ legible red background 4.5 }}
ForegroundNeutral={{ legible yellow background 4.5 }}
ForegroundPositive={{ legible green background 4.5 }}

[ColorEffects:Disabled][$i]
Color={{ background }}
ColorAmount=0
ColorEffect=0
ContrastAmount=0.55
ContrastEffect=1
IntensityAmount=0
IntensityEffect=0

# Off, but for a selection: in a window without the focus it is pale, as some
# lists draw their usual text on it.
[ColorEffects:Inactive][$i]
Enable=false
ChangeSelectionColor=true

[WM][$i]
activeBackground={{ background }}
activeForeground={{ foreground }}
inactiveBackground={{ background }}
inactiveForeground={{ light_foreground }}

[KDE]
contrast[$i]=2
frameContrast[$i]=0.12

# Nova only: what is no part of a colour scheme.
[General]
font[$i]=@font@
menuFont[$i]=@font@
toolBarFont[$i]=@font@
smallestReadableFont[$i]=@small@
fixed[$i]=@fixed@

[Icons]
Theme[$i]=@icons@

[KDE]
widgetStyle[$i]=Breeze
ShowIconsOnPushButtons[$i]=false
