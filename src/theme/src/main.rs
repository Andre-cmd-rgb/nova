//! nova-theme: Nova's theme engine.

mod adaptive;
mod backdrop;
mod background;
mod bar;
mod color;
mod daylight;
mod error;
mod fsutil;
mod image;
mod kind;
mod palette;
mod paths;
mod picker;
mod picture;
mod template;
mod theme;
mod thumbnails;
mod wallpaper;

use std::ffi::OsString;
use std::io::{self, Write};
use std::path::{Path, PathBuf};
use std::process::ExitCode;

use error::{Error, Result};
use image::Pixels;
use palette::{parse_amount, Palette, Rgb};
use paths::Paths;

const USAGE: &str = "\
Usage: nova-theme <command> [args]

  set <theme>               apply a theme
  refresh [--files]         apply the theme in use again, if its files, Nova's
                            templates or the time of day ask for it; --files
                            tells no app: for a login, before the desktop is up
  list [--colors]           list the installed themes; --colors adds each one's
                            background, foreground and accent, tab-separated
  current                   print the current theme
  pick                      choose a theme in the picker
  adaptive [auto|dark|light|daylight]
                            print what the adaptive theme goes by, or change it:
                            its picture, always dark, always light, or light by
                            day and dark by night
  accent [<#rrggbb>|theme]  print the accent picked, or pick the one every theme
                            is drawn in, lighter or darker where it must be to
                            read; theme, printed or picked, is each theme's own
  bg list [--thumbnails]    list the backgrounds offered for the current theme;
                            --thumbnails adds each one's thumbnail, whose it is
                            (nova or user), its file and its tile's thumbnail,
                            tab-separated
  bg current                print the background in use
  bg set <image>            use an image as the background
  bg add [--set] [--] <image>...
                            copy pictures into ~/Pictures/Wallpapers, and print
                            where each one is; --set uses the first
  bg add [--set] --stdin    the same for the picture open on the standard input
  bg next                   switch to the next background
  bg pick                   choose a background in the picker
  color [--file <colors.toml>] (--all | <key> [fallback])
                            resolve palette colors, by default the current theme's
  mix <#a> <#b> <amount>    blend a toward b by a fraction (0.3) or percent (30%)
  palette <image> [dark|light]
                            print the colors the adaptive theme takes from an
                            image, in the accent picked
  bar top <thickness> <#text> <#background> <width>x<height>[=<image>]...
                            for a see-through bar on screens of those sizes, one
                            with a background of its own naming it: the text
                            color that reads on the background there, and the
                            shade behind it: <#ink> <#shade> <strength>
  render <dir> <template>...
                            render templates into <dir> with <dir>/colors.toml
  greeter-file colors.toml|shell.toml
                            print the login screen's copy of the theme in use's
  wallpaper <colors.toml> <out> [<width>x<height>]
                            draw Nova's row of glass in a palette's colors
                            (3840x2400 by default): a .ppm as it is, any
                            other picture (.jpg, .png) saved by vips
  backdrop <colors.toml> <out.ppm>
                            draw that wallpaper as the lock and the login screen
                            show it: small, and blurred
";

fn main() -> ExitCode {
    let args: Vec<OsString> = std::env::args_os().skip(1).collect();
    let words: Option<Vec<&str>> = args.iter().map(|word| word.to_str()).collect();
    let done = words
        .ok_or_else(|| Error::new("a file's name is not in UTF-8: rename the file first"))
        .and_then(|words| run(&words));
    match done {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            // The shell may be gone, which read this: eprintln! would panic.
            let mut err = io::stderr();
            if !e.message.is_empty() {
                let _ = writeln!(err, "nova-theme: {}", e.message);
            }
            if e.usage {
                let _ = write!(err, "{USAGE}");
            }
            ExitCode::from(if e.usage { 2 } else { 1 })
        }
    }
}

fn run(args: &[&str]) -> Result<()> {
    match args {
        ["-h" | "--help" | "help"] => print_lines([USAGE.trim_end()]),
        ["mix", a, b, amount] => {
            let (Some(a), Some(b), Some(t)) = (Rgb::parse(a), Rgb::parse(b), parse_amount(amount))
            else {
                return Err(Error::usage("mix takes two #rrggbb colors and an amount"));
            };
            print_lines([a.mix(b, t)])
        }
        ["render", dir, templates @ ..] => {
            let templates: Vec<PathBuf> = templates.iter().map(PathBuf::from).collect();
            theme::render_dir(Path::new(dir), &templates)
        }
        ["color", rest @ ..] => color(rest),
        ["wallpaper", rest @ ..] => wallpaper(rest),
        ["backdrop", colors, out] => backdrop(colors, out),
        _ => on_paths(&Paths::from_env()?, args),
    }
}

fn on_paths(paths: &Paths, args: &[&str]) -> Result<()> {
    match args {
        ["set", name] => theme::set(paths, name),
        ["refresh"] => theme::refresh(paths, false),
        ["refresh", "--files"] => theme::refresh(paths, true),
        ["list"] => print_lines(theme::list(paths)),
        ["list", "--colors"] => print_lines(theme::list_colors(paths)),
        ["current"] => print_lines(theme::current(paths)),
        ["pick"] => theme::pick(paths),
        ["greeter-file", file @ ("colors.toml" | "shell.toml")] => {
            print_lines([theme::greeter_file(paths, file)?.trim_end()])
        }
        ["adaptive"] => theme::adaptive(paths, None),
        ["adaptive", choice] => theme::adaptive(paths, Some(choice)),
        ["accent"] => theme::accent(paths, None),
        ["accent", choice] => theme::accent(paths, Some(choice)),
        ["bg", "list"] => print_lines(background::list(paths)?.iter().map(|p| p.display())),
        ["bg", "list", "--thumbnails"] => print_lines(background::list_with_thumbnails(paths)?),
        ["bg", "add", rest @ ..] => add(paths, rest),
        ["bg", "current"] => print_lines(background::current(paths).iter().map(|p| p.display())),
        ["bg", "set", image] => background::set(paths, Path::new(image)),
        ["bg", "next"] => background::next(paths),
        ["bg", "pick"] => background::pick(paths),
        ["bar", "top", thickness, text, backdrop, screens @ ..] if !screens.is_empty() => {
            let (Ok(thickness), Some(screens), Some(text), Some(backdrop)) = (
                thickness.parse(),
                screens
                    .iter()
                    .map(|word| screen(paths, word))
                    .collect::<Option<Vec<_>>>(),
                Rgb::parse(text),
                Rgb::parse(backdrop),
            ) else {
                return Err(Error::usage(
                    "bar takes a thickness, two #rrggbb colors and the screens' sizes",
                ));
            };
            let ink = bar::on_background(paths, thickness, &screens, text, backdrop);
            print_lines([format!("{} {} {:.2}", ink.ink, ink.shade, ink.strength)])
        }
        ["palette", image, mode @ ..] if mode.len() <= 1 => {
            let mode = mode.first().map(|word| {
                adaptive::Mode::parse(word).ok_or_else(|| Error::usage("the mode is dark or light"))
            });
            let pixels = thumbnails::sample(paths, Path::new(image))?;
            let colors = adaptive::colors(&pixels.rgb, mode.transpose()?);
            let colors = theme::in_accent(paths, Palette::from_text(&colors));
            print_lines([format!(
                "# The adaptive theme's colors, taken from\n# {image}\n{}",
                colors.to_toml().trim_end()
            )])
        }
        _ => Err(Error::usage("")),
    }
}

/// `bg add`. --no-symlinks, which the desktop portal gives, asks for nothing:
/// the picture is its open file, and only a picture is ever copied.
fn add(paths: &Paths, args: &[&str]) -> Result<()> {
    let (options, images) = match args.iter().position(|word| *word == "--") {
        Some(at) => (&args[..at], &args[at + 1..]),
        None => args.split_at(args.iter().take_while(|w| w.starts_with("--")).count()),
    };
    let known = ["--set", "--no-symlinks", "--stdin"];
    if let Some(other) = options.iter().find(|word| !known.contains(word)) {
        return Err(Error::usage(format!("bg add: unknown option {other}")));
    }
    let pictures = match (options.contains(&"--stdin"), images) {
        (true, []) => vec![picture::standard_input()?],
        (false, [_, ..]) => images
            .iter()
            .map(|image| picture::open(Path::new(image)))
            .collect::<Result<_>>()?,
        _ => return Err(Error::usage("bg add takes pictures, or --stdin and none")),
    };
    let kept = background::add(paths, pictures)?;
    print_lines(kept.iter().map(|p| p.display()))?;
    match kept.first() {
        Some(first) if options.contains(&"--set") => background::set(paths, first),
        _ => Ok(()),
    }
}

fn wallpaper(args: &[&str]) -> Result<()> {
    let (colors, out, size) = match args {
        [colors, out] => (colors, out, Some(wallpaper::SHIPPED)),
        [colors, out, given] => (colors, out, size(given)),
        _ => (&"", &"", None),
    };
    let Some(size) = size.filter(|(w, h)| [w, h].iter().all(|n| (16..=16384).contains(*n))) else {
        return Err(Error::usage(
            "wallpaper takes a colors.toml, a file to draw and a size up to 16384x16384",
        ));
    };
    let look = look(colors)?;
    let pixels = wallpaper::render(&look, size);
    wallpaper::save(Path::new(out), size, &pixels, &look)
}

fn backdrop(colors: &str, out: &str) -> Result<()> {
    let (width, height) = (384, 240);
    let drawn = wallpaper::render(&look(colors)?, (width, height));
    let (drawn, _) = drawn.as_chunks::<3>();
    let pixels = Pixels {
        width: width as usize,
        height: height as usize,
        rgb: drawn.iter().map(|p| Rgb(p[0], p[1], p[2])).collect(),
    };
    backdrop::save(Path::new(out), "P6\n", &backdrop::blur(&pixels))
}

fn look(colors: &str) -> Result<wallpaper::Look> {
    wallpaper::Look::from_palette(&Palette::load(Path::new(colors))?)
        .map_err(|e| Error::new(format!("{colors}: {e}")))
}

fn print_lines<T: std::fmt::Display>(lines: impl IntoIterator<Item = T>) -> Result<()> {
    let mut out = io::stdout().lock();
    for line in lines {
        writeln!(out, "{line}")?;
    }
    Ok(())
}

/// `color [--file <colors.toml>] (--all | <key> [fallback])`. A missing key
/// tries the fallback as a key, then prints the fallback itself.
fn color(args: &[&str]) -> Result<()> {
    let mut file = None;
    let mut all = false;
    let mut words = Vec::new();
    let mut args = args.iter();
    while let Some(&arg) = args.next() {
        match arg {
            "--file" => {
                file = Some(PathBuf::from(
                    args.next()
                        .ok_or_else(|| Error::usage("--file needs a path"))?,
                ))
            }
            "--all" => all = true,
            _ if arg.starts_with('-') => return Err(Error::usage(format!("unknown option {arg}"))),
            _ => words.push(arg),
        }
    }
    let file = match file {
        Some(file) => file,
        None => Paths::from_env()?.theme().join("colors.toml"),
    };

    let palette = Palette::load(&file)?;
    match (all, words.as_slice()) {
        (true, []) => print_lines(palette.iter().map(|(k, v)| format!("{k}\t{v}"))),
        (false, [key, fallback @ ..]) if fallback.len() <= 1 => {
            let value = palette
                .get(key)
                .or_else(|| fallback.first().map(|f| palette.get(f).unwrap_or(f)));
            match value {
                Some(value) => print_lines([value]),
                None => Err(Error::new(format!("no color named '{key}'"))),
            }
        }
        _ => Err(Error::usage(
            "color takes --all, or a key and an optional fallback",
        )),
    }
}

/// <width>x<height>.
fn size(size: &str) -> Option<(u32, u32)> {
    let (width, height) = size.split_once('x')?;
    Some((width.parse().ok()?, height.parse().ok()?))
}

/// <width>x<height>[=<image>]: a screen's size and its background, which is
/// the one in use unless it has its own.
fn screen(paths: &Paths, word: &str) -> Option<((u32, u32), PathBuf)> {
    match word.split_once('=') {
        Some((screen, own)) => Some((size(screen)?, own.into())),
        None => Some((size(word)?, paths.background())),
    }
}
