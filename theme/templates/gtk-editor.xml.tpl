<?xml version="1.0" encoding="UTF-8"?>
<!-- The page of GNOME's text editors, with the words of a program in the same
     colours as in the other editors (zed.json.tpl). -->
<style-scheme id="nova-{{ mode }}" name="Nova" version="1.0">
  <metadata>
    <property name="variant">{{ mode }}</property>
    <!-- For an editor somebody set to the other mode. -->
    <property name="{{ if_dark light dark }}-variant">{{ if_dark Adwaita Adwaita-dark }}</property>
    <!-- The window around the page, as in gtk4.css.tpl. -->
    <property name="window_bg_color">{{ background }}</property>
    <property name="window_fg_color">{{ foreground }}</property>
    <property name="headerbar_bg_color">{{ background }}</property>
    <property name="headerbar_fg_color">{{ foreground }}</property>
    <property name="sidebar_bg_color">{{ dark_background }}</property>
    <property name="sidebar_fg_color">{{ foreground }}</property>
    <property name="popover_bg_color">{{ mix background foreground 4% }}</property>
    <property name="popover_fg_color">{{ foreground }}</property>
    <property name="accent_bg_color">{{ accent }}</property>
    <property name="accent_fg_color">{{ on accent }}</property>
    <property name="accent_color">{{ legible accent background 4.5 }}</property>
  </metadata>

  <style name="text" foreground="{{ foreground }}" background="{{ background }}"/>
  <style name="selection" background="{{ legible (legible selection_background foreground 5) muted 3.3 }}"/>
  <style name="cursor" foreground="{{ cursor }}"/>
  <style name="current-line" background="{{ mix background foreground 4% }}"/>
  <style name="line-numbers" foreground="{{ legible dark_foreground background 2.5 }}" background="{{ background }}"/>
  <style name="current-line-number" foreground="{{ foreground }}" background="{{ mix background foreground 4% }}"/>
  <style name="bracket-match" background="{{ mix background accent 22% }}" bold="true"/>
  <style name="search-match" background="{{ mix background yellow 22% }}"/>
  <style name="draw-spaces" foreground="{{ mix background foreground 25% }}"/>
  <style name="background-pattern" background="{{ mix background foreground 4% }}"/>
  <style name="right-margin" foreground="{{ foreground }}" background="{{ foreground }}"/>
  <style name="map-overlay" background="{{ foreground }}"/>

  <style name="def:comment" foreground="{{ muted }}" italic="true"/>
  <style name="def:doc-comment-element" foreground="{{ muted }}" italic="true" bold="true"/>
  <style name="def:constant" foreground="{{ legible orange background 4.5 }}"/>
  <style name="def:string" foreground="{{ color2 }}"/>
  <style name="def:special-char" foreground="{{ color6 }}"/>
  <style name="def:statement" foreground="{{ color5 }}"/>
  <style name="def:preprocessor" foreground="{{ legible orange background 4.5 }}"/>
  <style name="def:type" foreground="{{ color3 }}"/>
  <style name="def:function" foreground="{{ color4 }}"/>
  <style name="def:builtin" foreground="{{ color4 }}"/>
  <style name="def:identifier" foreground="{{ foreground }}"/>
  <style name="def:operator" foreground="{{ color6 }}"/>
  <style name="def:heading" foreground="{{ color4 }}" bold="true"/>
  <style name="def:list-marker" foreground="{{ color6 }}"/>
  <style name="def:inline-code" foreground="{{ color2 }}"/>
  <style name="def:preformatted-section" foreground="{{ color2 }}"/>
  <style name="def:link-text" foreground="{{ legible accent background 4.5 }}"/>
  <style name="def:link-destination" foreground="{{ color6 }}" underline="single"/>
  <style name="def:net-address" foreground="{{ color6 }}" underline="single"/>
  <style name="def:emphasis" italic="true"/>
  <style name="def:strong-emphasis" bold="true"/>
  <style name="def:underlined" underline="single"/>
  <style name="def:deletion" strikethrough="true"/>
  <style name="def:insertion" foreground="{{ color2 }}"/>
  <style name="def:note" foreground="{{ legible yellow background 4.5 }}" bold="true"/>
  <style name="def:error" underline="error" underline-color="{{ red }}"/>
  <style name="def:warning" underline="error" underline-color="{{ yellow }}"/>

  <style name="css:property-name" foreground="{{ color6 }}"/>
  <style name="diff:added-line" foreground="{{ color2 }}"/>
  <style name="diff:removed-line" foreground="{{ color1 }}"/>
  <style name="diff:changed-line" foreground="{{ color3 }}"/>
  <style name="diff:location" foreground="{{ muted }}"/>
  <style name="xml:element-name" foreground="{{ color1 }}"/>
  <style name="xml:attribute-name" foreground="{{ color3 }}"/>
  <style name="xml:attribute-value" foreground="{{ color2 }}"/>
</style-scheme>
