# KDE's colours and controls, read in Nova's session only. [$i] locks a group or
# a key, so that it wins over Plasma's own ~/.config/kdeglobals.
[General]
Name=Nova
ColorScheme[$i]=Nova

[Colors:Window][$i]
BackgroundNormal={{ background_rgb }}
BackgroundAlternate={{ mix_rgb background foreground 4% }}
DecorationFocus={{ accent_rgb }}
DecorationHover={{ accent_rgb }}
ForegroundNormal={{ foreground_rgb }}
ForegroundInactive={{ light_foreground_rgb }}
ForegroundActive={{ accent_rgb }}
ForegroundLink={{ accent_rgb }}
ForegroundVisited={{ magenta_rgb }}
ForegroundNegative={{ red_rgb }}
ForegroundNeutral={{ yellow_rgb }}
ForegroundPositive={{ green_rgb }}

[Colors:View][$i]
BackgroundNormal={{ background_rgb }}
BackgroundAlternate={{ mix_rgb background foreground 4% }}
DecorationFocus={{ accent_rgb }}
DecorationHover={{ accent_rgb }}
ForegroundNormal={{ foreground_rgb }}
ForegroundInactive={{ light_foreground_rgb }}
ForegroundActive={{ accent_rgb }}
ForegroundLink={{ accent_rgb }}
ForegroundVisited={{ magenta_rgb }}
ForegroundNegative={{ red_rgb }}
ForegroundNeutral={{ yellow_rgb }}
ForegroundPositive={{ green_rgb }}

[Colors:Button][$i]
BackgroundNormal={{ mix_rgb background foreground 8% }}
BackgroundAlternate={{ mix_rgb background accent 30% }}
DecorationFocus={{ accent_rgb }}
DecorationHover={{ accent_rgb }}
ForegroundNormal={{ foreground_rgb }}
ForegroundInactive={{ light_foreground_rgb }}
ForegroundActive={{ accent_rgb }}
ForegroundLink={{ accent_rgb }}
ForegroundVisited={{ magenta_rgb }}
ForegroundNegative={{ red_rgb }}
ForegroundNeutral={{ yellow_rgb }}
ForegroundPositive={{ green_rgb }}

[Colors:Selection][$i]
BackgroundNormal={{ accent_rgb }}
BackgroundAlternate={{ mix_rgb background accent 30% }}
DecorationFocus={{ accent_rgb }}
DecorationHover={{ accent_rgb }}
ForegroundNormal={{ background_rgb }}
ForegroundInactive={{ mix_rgb background accent 25% }}
ForegroundActive={{ background_rgb }}
ForegroundLink={{ background_rgb }}
ForegroundVisited={{ background_rgb }}
ForegroundNegative={{ background_rgb }}
ForegroundNeutral={{ background_rgb }}
ForegroundPositive={{ background_rgb }}

[Colors:Tooltip][$i]
BackgroundNormal={{ mix_rgb background foreground 4% }}
BackgroundAlternate={{ background_rgb }}
DecorationFocus={{ accent_rgb }}
DecorationHover={{ accent_rgb }}
ForegroundNormal={{ foreground_rgb }}
ForegroundInactive={{ light_foreground_rgb }}
ForegroundActive={{ accent_rgb }}
ForegroundLink={{ accent_rgb }}
ForegroundVisited={{ magenta_rgb }}
ForegroundNegative={{ red_rgb }}
ForegroundNeutral={{ yellow_rgb }}
ForegroundPositive={{ green_rgb }}

[Colors:Complementary][$i]
BackgroundNormal={{ dark_background_rgb }}
BackgroundAlternate={{ mix_rgb background foreground 4% }}
DecorationFocus={{ accent_rgb }}
DecorationHover={{ accent_rgb }}
ForegroundNormal={{ foreground_rgb }}
ForegroundInactive={{ light_foreground_rgb }}
ForegroundActive={{ accent_rgb }}
ForegroundLink={{ accent_rgb }}
ForegroundVisited={{ magenta_rgb }}
ForegroundNegative={{ red_rgb }}
ForegroundNeutral={{ yellow_rgb }}
ForegroundPositive={{ green_rgb }}

[Colors:Header][$i]
BackgroundNormal={{ background_rgb }}
BackgroundAlternate={{ mix_rgb background foreground 4% }}
DecorationFocus={{ accent_rgb }}
DecorationHover={{ accent_rgb }}
ForegroundNormal={{ foreground_rgb }}
ForegroundInactive={{ light_foreground_rgb }}
ForegroundActive={{ accent_rgb }}
ForegroundLink={{ accent_rgb }}
ForegroundVisited={{ magenta_rgb }}
ForegroundNegative={{ red_rgb }}
ForegroundNeutral={{ yellow_rgb }}
ForegroundPositive={{ green_rgb }}

[Colors:Header][Inactive][$i]
BackgroundNormal={{ background_rgb }}
BackgroundAlternate={{ mix_rgb background foreground 4% }}
DecorationFocus={{ accent_rgb }}
DecorationHover={{ accent_rgb }}
ForegroundNormal={{ foreground_rgb }}
ForegroundInactive={{ light_foreground_rgb }}
ForegroundActive={{ accent_rgb }}
ForegroundLink={{ accent_rgb }}
ForegroundVisited={{ magenta_rgb }}
ForegroundNegative={{ red_rgb }}
ForegroundNeutral={{ yellow_rgb }}
ForegroundPositive={{ green_rgb }}

[ColorEffects:Disabled][$i]
Color={{ background_rgb }}
ColorAmount=0
ColorEffect=0
ContrastAmount=0.55
ContrastEffect=1
IntensityAmount=0
IntensityEffect=0

[ColorEffects:Inactive][$i]
Enable=false

[WM][$i]
activeBackground={{ background_rgb }}
activeForeground={{ foreground_rgb }}
inactiveBackground={{ background_rgb }}
inactiveForeground={{ light_foreground_rgb }}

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
