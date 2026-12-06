//! nova-theme: Nova's theme engine.

mod adaptive;
mod backdrop;
mod background;
mod bar;
mod color;
mod error;
mod fsutil;
mod image;
mod kind;
mod palette;
mod paths;
mod picker;
mod picture;
mod sandbox;
mod sharp;
mod sys;
mod template;
mod theme;
mod wallpaper;

use std::io::{self, Write};
use std::path::{Path, PathBuf};
use std::process::ExitCode;

use error::{Context, Error, Result};
use palette::{parse_amount, Palette, Rgb};
use paths::Paths;
use picture::Links;

const USAGE: &str = "\
Usage: nova-theme <command> [args]

  set <theme>               apply a theme
  refresh                   render and apply the theme in use again, if Nova's
                            templates or the theme's files changed since
  list [--colors]           list the installed themes; --colors adds each one's
                            background, foreground and accent, tab-separated
  current                   print the current theme
  pick                      choose a theme in the picker
  bg list [--thumbnails]    list the backgrounds offered for the current theme;
                            --thumbnails adds each one's thumbnail, whose it is
                            (nova or user), its file and its tile's thumbnail,
                            tab-separated
  bg current                print the background in use
  bg set <image>            use an image as the background
  bg add [--set] [--no-symlinks] [--] <image>...
                            copy pictures into ~/Pictures/Wallpapers, and print
                            where each one is; --set uses the first,
                            --no-symlinks refuses one reached through a link
  bg add [--set] [--no-symlinks] --stdin
                            the same for the picture open on the standard
                            input (the desktop portal's Set as Background)
  bg next                   switch to the next background
  bg pick                   choose a background in the picker
  backdrop                  make the lock screen's backdrop again: the
                            background, small and blurred as the lock shows it
                            (made by itself whenever the background changes),
                            and mirror it for the login screen
  greeter-copy <file>       print the picture <file> names, for the login
                            screen's copy: a picture Nova can show, reached
                            through no link an app could have made; for a
                            copy of Nova's wallpaper drawn for the screens,
                            the installed one
  greeter-file <file>       print the login screen's copy of the theme's
                            colors.toml, shell.toml or chromium.theme, made
                            from its palette
  color [--file <colors.toml>] (--all | <key> [fallback])
                            resolve palette colors, by default the current theme's
  mix <#a> <#b> <amount>    blend a toward b by a fraction (0.3) or percent (30%)
  adaptive [auto|dark|light]
                            print whether the adaptive theme is dark, light or
                            as its background is, or make it so
  palette <image> [dark|light]
                            print the palette the adaptive theme takes from an
                            image
  bar <edge> <thickness> <width>x<height> <#text> <#background>
                            for a see-through bar on that edge of a screen of
                            that size: the text color that reads on the
                            background there, and the shade behind it:
                            <#ink> <#shade> <strength>
  render <dir> <template>...
                            render templates into <dir> with <dir>/colors.toml
  sharpen [<width>x<height>...]
                            draw Nova's wallpaper in use again for the screens
                            (Hyprland's, else of those sizes) where one needs
                            more pixels than the installed picture has or
                            another shape, at the lowest priority, and show
                            it; with no size, in the background, the closest
                            picture there is shown until then
  wallpaper [--design stepped|wave|depth] <colors.toml> <out> [<width>x<height>]
                            draw one of Nova's wallpapers (stepped by
                            default) in a palette's colors (3840x2400 by
                            default): a .ppm as it is, any other picture
                            (.jpg, .png) saved by vips
";

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    match run(&args) {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) if e.usage => {
            if !e.message.is_empty() {
                eprintln!("nova-theme: {}", printable(&e.message));
            }
            eprint!("{USAGE}");
            ExitCode::from(2)
        }
        Err(e) => {
            eprintln!("nova-theme: {}", printable(&e.message));
            ExitCode::FAILURE
        }
    }
}

/// <text> without control characters, for a line printed: a file's name
/// may hold a line break or a terminal's escape.
fn printable(text: &str) -> String {
    text.chars().filter(|c| !c.is_control()).collect()
}

fn run(args: &[&str]) -> Result<()> {
    match args {
        ["-h" | "--help" | "help"] => {
            print!("{USAGE}");
            Ok(())
        }
        ["mix", a, b, amount] => {
            let (Some(a), Some(b), Some(t)) = (Rgb::parse(a), Rgb::parse(b), parse_amount(amount))
            else {
                return Err(Error::usage("mix takes two #rrggbb colors and an amount"));
            };
            println!("{}", a.mix(b, t));
            Ok(())
        }
        ["render", dir, templates @ ..] => {
            let templates: Vec<PathBuf> = templates.iter().map(PathBuf::from).collect();
            theme::render_dir(Path::new(dir), &templates)
        }
        ["color", rest @ ..] => color(rest),
        ["greeter-copy", file] => {
            // A copy of Nova's wallpaper drawn for the screens is the
            // installed picture's, as the lock's backdrop is: a file of the
            // system's, reached as any other.
            let paths = Paths::from_env()?;
            let file = Path::new(file);
            let named = sharp::behind(&paths, file).unwrap_or_else(|| file.to_path_buf());
            let out = Path::new("standard output");
            picture::named_by(&paths, &named)?.copy_to(&mut io::stdout().lock(), out)
        }
        ["wallpaper", rest @ ..] => {
            let (design, rest) = match rest {
                ["--design", word, rest @ ..] => (
                    wallpaper::Design::from_word(word).ok_or_else(|| {
                        Error::usage(format!(
                            "wallpaper: no design \"{word}\" (stepped, wave or depth)"
                        ))
                    })?,
                    rest,
                ),
                _ => (wallpaper::Design::Stepped, rest),
            };
            let [colors, out, size @ ..] = rest else {
                return Err(Error::usage(
                    "wallpaper takes a colors.toml and a file to draw",
                ));
            };
            if size.len() > 1 {
                return Err(Error::usage("wallpaper takes one size at most"));
            }
            let (width, height) = match size.first() {
                Some(size) => picture_size(size)?,
                None => wallpaper::SHIPPED,
            };
            let look = wallpaper::Look::from_palette(&Palette::load(Path::new(colors))?)
                .map_err(|e| Error::new(format!("{colors}: {e}")))?;
            // The folder named, opened once: written in only through it.
            let out = std::path::absolute(out).context(out)?;
            let (Some(dir), Some(name)) = (out.parent(), out.file_name()) else {
                return Err(Error::usage(format!(
                    "wallpaper: {} is no file",
                    out.display()
                )));
            };
            let folder = picture::Folder::open(dir, Links::Follow)?;
            let pixels =
                wallpaper::render(&look, wallpaper::Frame::screen((width, height)), design);
            wallpaper::save(
                &folder,
                name,
                (width, height),
                pixels,
                look.jpeg_quality(),
                wallpaper::Saving::Smallest,
            )
        }
        _ => {
            let paths = Paths::from_env()?;
            match args {
                ["greeter-file", file] => {
                    print!("{}", theme::greeter_file(&paths, file)?);
                    Ok(())
                }
                ["set", name] => theme::set(&paths, name),
                ["refresh"] => theme::refresh(&paths),
                ["list"] => print_lines(theme::list(&paths)),
                ["list", "--colors"] => print_lines(theme::list_colors(&paths)),
                ["current"] => print_lines(theme::current(&paths)),
                ["pick"] => theme::pick(&paths),
                ["bg", "list"] => print_lines(background::list(&paths)?.iter().map(|p| shown(p))),
                ["bg", "list", "--thumbnails"] => {
                    print_lines(background::list_with_thumbnails(&paths)?)
                }
                ["bg", "add", rest @ ..] => {
                    let (options, named) = match rest.iter().position(|w| *w == "--") {
                        Some(at) => (&rest[..at], &rest[at + 1..]),
                        None => {
                            let at = rest.iter().position(|w| !w.starts_with("--"));
                            rest.split_at(at.unwrap_or(rest.len()))
                        }
                    };
                    let mut set = false;
                    let mut links = Links::Follow;
                    let mut stdin = false;
                    for option in options {
                        match *option {
                            "--set" => set = true,
                            "--no-symlinks" => links = Links::Refuse,
                            "--stdin" => stdin = true,
                            other => {
                                return Err(Error::usage(format!("bg add: unknown option {other}")))
                            }
                        }
                    }
                    let kept = if stdin {
                        if !named.is_empty() {
                            return Err(Error::usage("bg add --stdin takes no pictures"));
                        }
                        vec![background::add_open(
                            &paths,
                            picture::standard_input()?,
                            links,
                        )?]
                    } else {
                        if named.is_empty() {
                            return Err(Error::usage("bg add takes the pictures to add"));
                        }
                        let images: Vec<&Path> = named.iter().map(Path::new).collect();
                        background::add(&paths, &images, links)?
                    };
                    print_lines(kept.iter().map(|p| shown(p)))?;
                    match kept.first() {
                        Some(first) if set => background::set(&paths, first),
                        _ => Ok(()),
                    }
                }
                ["bg", "current"] => {
                    print_lines(background::current(&paths).iter().map(|p| shown(p)))
                }
                ["bg", "set", image] => background::set(&paths, Path::new(image)),
                ["bg", "next"] => background::next(&paths),
                ["bg", "pick"] => background::pick(&paths),
                ["backdrop"] => backdrop::renew(&paths, true),
                ["sharpen"] => sharp::sharpen_now(&paths),
                ["sharpen", sizes @ ..] => {
                    let screens = sizes
                        .iter()
                        .map(|size| picture_size(size))
                        .collect::<Result<Vec<_>>>()?;
                    sharp::sharpen(&paths, &screens)
                }
                ["adaptive"] => theme::adaptive(&paths, None),
                ["adaptive", choice] => theme::adaptive(&paths, Some(choice)),
                ["bar", edge, thickness, screen, text, backdrop] => {
                    let asked = (|| {
                        let (width, height) = screen.split_once('x')?;
                        Some((
                            image::Edge::parse(edge)?,
                            thickness.parse::<u32>().ok()?,
                            (width.parse::<u32>().ok()?, height.parse::<u32>().ok()?),
                            Rgb::parse(text)?,
                            Rgb::parse(backdrop)?,
                        ))
                    })();
                    let Some((edge, thickness, screen, text, backdrop)) = asked else {
                        return Err(Error::usage(
                            "bar takes an edge, a thickness, a screen size and two #rrggbb colors",
                        ));
                    };
                    let ink = bar::on_background(&paths, edge, thickness, screen, text, backdrop);
                    println!("{} {} {:.2}", ink.ink, ink.shade, ink.strength);
                    Ok(())
                }
                ["palette", image, mode @ ..] if mode.len() <= 1 => {
                    let mode = match mode.first() {
                        Some(word) => Some(
                            adaptive::Mode::parse(word)
                                .ok_or_else(|| Error::usage("the mode is dark or light"))?,
                        ),
                        None => None,
                    };
                    print!("{}", theme::palette_from(&paths, Path::new(image), mode)?);
                    Ok(())
                }
                _ => Err(Error::usage("")),
            }
        }
    }
}

/// A path as a line of a listing.
fn shown(path: &Path) -> String {
    printable(&path.display().to_string())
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

/// A picture's size as <width>x<height>.
fn picture_size(size: &str) -> Result<(u32, u32)> {
    size.split_once('x')
        .and_then(|(w, h)| Some((w.parse::<u32>().ok()?, h.parse::<u32>().ok()?)))
        .filter(|&(w, h)| (16..=16384).contains(&w) && (16..=16384).contains(&h))
        .ok_or_else(|| Error::usage("the size is <width>x<height>, 16 to 16384 each"))
}
