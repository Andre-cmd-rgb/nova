//! The row of glass capsules each of Nova's wallpapers is (see wallpaper.rs):
//! each design's layout and light (`layout`), where its capsules are
//! (`caps`), and the picture.
//!
//! In units of the design's height, from the picture's middle, x to the
//! right and y down.

use super::*;

/// A design's layout and light.
pub(super) struct Layout {
    count: usize,
    /// The capsules' width and height, before `grow`.
    width: f32,
    height: f32,
    /// From one capsule's edge to the next one's: less than none overlaps.
    gap: f32,
    /// Each capsule's place up or down, by its place along the row (0 to 1).
    stagger: fn(f32) -> f32,
    /// The last capsule's size over the first's, the rest in between: a
    /// row seen a little from one end.
    grow: f32,
    /// The back face's offset from the front one, in radii: the side of the
    /// slab that shows.
    pub(super) wall: Point,
    /// Toward the light outside, in the picture's plane (y down).
    light: Point,
    /// Which capsule is in front where two overlap.
    right_in_front: bool,
    /// How far along the row the color moves from a capsule's top to its foot.
    pub(super) hue_span: f32,
    /// How much the light inside leans across a capsule.
    lean: f32,
}

pub(super) fn layout(design: Design) -> Layout {
    let unit = |x: f32, y: f32| {
        let n = (x * x + y * y).sqrt();
        (x / n, y / n)
    };
    match design {
        Design::Stepped => Layout {
            count: 5,
            width: 0.25,
            height: 0.54,
            gap: -0.022,
            stagger: |t| 0.035 - 0.07 * t,
            grow: 1.0,
            wall: (0.19, 0.025),
            light: unit(0.55, -0.83),
            right_in_front: false,
            hue_span: 0.22,
            lean: -0.05,
        },
        Design::Wave => Layout {
            count: 7,
            width: 0.172,
            height: 0.53,
            gap: -0.014,
            stagger: |t| 0.024 * (std::f32::consts::TAU * t).sin(),
            grow: 1.0,
            wall: (-0.19, 0.025),
            light: unit(-0.6, -0.8),
            right_in_front: true,
            hue_span: 0.16,
            lean: 0.05,
        },
        Design::Depth => Layout {
            count: 5,
            width: 0.255,
            height: 0.6,
            gap: 0.028,
            stagger: |_| 0.0,
            grow: 0.74,
            wall: (0.06, -0.14),
            light: unit(0.15, -1.0),
            right_in_front: false,
            hue_span: 0.2,
            lean: 0.0,
        },
    }
}

/// The row's box, its back faces in it, is centred this far under the
/// picture's middle: the middle of what a 21:9 screen shows under the bar,
/// which leaves it as much room above as below there.
const CENTRE: f32 = 0.006;

pub(super) struct Cap {
    /// The middles of the front face's round ends, and its radius.
    top: Point,
    foot: Point,
    pub(super) radius: f32,
    /// The back face's, the same moved.
    back_top: Point,
    back_foot: Point,
    /// Its middle across, its top and its height.
    pub(super) x: f32,
    pub(super) y0: f32,
    pub(super) tall: f32,
    /// Its place along the row, 0 to 1.
    pub(super) t: f32,
    reach: [f32; 4],
}

/// A rim's width, in heights: a line widened to the pixel it falls in, so
/// that a copy drawn at another size has the same rims.
const RIM: f32 = 0.0007;

const HALO_REACH: f32 = 0.25;
const SHADOW_REACH: f32 = 0.25;

pub(super) fn caps(design: &Layout) -> Vec<Cap> {
    let n = design.count;
    let last = (n - 1).max(1) as f32;
    let size = |i: usize| design.grow.powf(i as f32 / last);
    // Up or down so that the row's box is centred at `CENTRE`.
    let (mut top, mut bottom) = (f32::MAX, f32::MIN);
    for i in 0..n {
        let k = size(i);
        let middle = (design.stagger)(i as f32 / last);
        let wall = design.wall.1 * design.width * k / 2.0;
        top = top.min(middle - design.height * k / 2.0 + wall.min(0.0));
        bottom = bottom.max(middle + design.height * k / 2.0 + wall.max(0.0));
    }
    let raise = CENTRE - (top + bottom) / 2.0;
    // Each capsule's middle across, edge to edge with `gap` between.
    let mut xs = vec![0.0f32; n];
    for i in 1..n {
        let (a, b) = (size(i - 1), size(i));
        xs[i] = xs[i - 1] + design.width * (a + b) / 2.0 + design.gap * (a + b) / 2.0;
    }
    let shift =
        (xs[0] - design.width * size(0) / 2.0 + xs[n - 1] + design.width * size(n - 1) / 2.0) / 2.0;
    (0..n)
        .map(|i| {
            let k = size(i);
            let t = i as f32 / last;
            let radius = design.width * k / 2.0;
            let tall = design.height * k;
            let x = xs[i] - shift;
            let middle = raise + (design.stagger)(t);
            let half = tall / 2.0 - radius;
            let top = (x, middle - half);
            let foot = (x, middle + half);
            let wall = (design.wall.0 * radius, design.wall.1 * radius);
            let back_top = (top.0 + wall.0, top.1 + wall.1);
            let back_foot = (foot.0 + wall.0, foot.1 + wall.1);
            let grow = HALO_REACH.max(SHADOW_REACH) + radius;
            let reach = [
                x - grow - wall.0.abs(),
                top.1 - grow - wall.1.abs(),
                x + grow + wall.0.abs(),
                foot.1 + grow + wall.1.abs(),
            ];
            Cap {
                top,
                foot,
                radius,
                back_top,
                back_foot,
                x,
                y0: middle - tall / 2.0,
                tall,
                t,
                reach,
            }
        })
        .collect()
}

/// The row's box, its back faces in it: its left, top, right and bottom.
pub(super) fn bounds(design: &Layout) -> [f32; 4] {
    let mut found = [f32::MAX, f32::MAX, f32::MIN, f32::MIN];
    for c in caps(design) {
        for (top, foot) in [(c.top, c.foot), (c.back_top, c.back_foot)] {
            found[0] = found[0].min(top.0 - c.radius);
            found[1] = found[1].min(top.1 - c.radius);
            found[2] = found[2].max(top.0 + c.radius);
            found[3] = found[3].max(foot.1 + c.radius);
        }
    }
    found
}

/// The row's width, in heights, from the middle out on its wider side and
/// as much on the other.
pub(super) fn width(design: Design) -> f32 {
    let [left, _, right, _] = bounds(&layout(design));
    2.0 * left.abs().max(right.abs())
}

/// The glass's color all along the row, a little past each end, as `vivid`
/// gives it.
struct Tints(Vec<Linear>);

const TINTS: usize = 512;
const TINT_FROM: f32 = -0.3;
const TINT_TO: f32 = 1.3;

impl Tints {
    fn new(look: &Look) -> Tints {
        Tints(
            (0..TINTS)
                .map(|i| {
                    let t = TINT_FROM + (TINT_TO - TINT_FROM) * i as f32 / (TINTS - 1) as f32;
                    // No channel quite none: raised to a small power
                    // (`deeper`), one that leaves none would jump.
                    vivid(look, f64::from(t)).map(|c| 0.035 + 0.965 * c)
                })
                .collect(),
        )
    }

    fn at(&self, t: f32) -> Linear {
        let at = ((t - TINT_FROM) / (TINT_TO - TINT_FROM) * (TINTS - 1) as f32)
            .clamp(0.0, (TINTS - 1) as f32);
        let i = (at as usize).min(TINTS - 2);
        mix(self.0[i], self.0[i + 1], at - i as f32)
    }
}

/// How much more colorful, for its lightness, a muted palette's glass may
/// be drawn than `Look::cap` (its own colors): lifted, never neon.
pub(super) const HELD: f32 = 1.8;

/// The glass's color at `t` along the row: the row's color at a middle
/// lightness and more colorful than it, its hue kept, so that a muted
/// palette's glass is as rich as its own accents allow and a clear one's
/// vivid; as the share of each channel the glass lets through, the
/// strongest 1. A grey is clear glass, with a trace of its own lightness on
/// a light ground.
pub(super) fn vivid(look: &Look, t: f64) -> Linear {
    let color = look.along(t);
    if color.c < GREY {
        if !look.light {
            return [1.0; 3];
        }
        let own = linear(Oklch::new(color.l.max(0.25), 0.0, color.h))[1];
        return [1.0 - 0.15 * (1.0 - own); 3];
    }
    let (lift, most) = if look.boost < MOST_BOOST {
        (1.8, 0.22)
    } else {
        (1.7, 0.25)
    };
    let rgb = linear(Oklch::new(0.6, (color.c * lift).clamp(0.13, most), color.h));
    let most = rgb[0].max(rgb[1]).max(rgb[2]).max(1e-4);
    rgb.map(|c| c / most)
}

/// On a dark ground, the light inside the glass `v` of the way down from its
/// top: pale near the top, where the light is, in its color down to a little
/// below the middle, and under that dark, clear glass.
fn inside(tint: Linear, v: f32) -> Linear {
    let v = v.clamp(-0.2, 1.2);
    let depth = 0.3 + 2.7 * (v.max(0.0) / 0.78).powf(1.5);
    let strength = 1.1 * (-(v.max(0.0) / 0.47).powi(4)).exp() + 0.002;
    // A small pale crown where the light is.
    let crown = 0.35 * (-(v / 0.13).powi(2)).exp();
    add(
        scale(deeper(tint, depth), strength),
        scale(mix([1.0; 3], tint, 0.4), crown),
    )
}

/// On a light ground, the share of the ground's light the glass lets through
/// `v` of the way down: a pale tint at the top, its color, deeper at the
/// foot. A little of every color comes through, or two of the glasses' purest
/// would be a neon that no light palette has.
fn passing(tint: Linear, v: f32) -> Linear {
    let v = v.clamp(0.0, 1.0);
    let depth = 0.2 + 1.2 * v.powf(1.3);
    let tint = mix([1.0; 3], tint, 0.85);
    scale(deeper(tint, depth), 1.0 - 0.18 * v * v)
}

/// The picture `frame` shows, as `render` draws it, in `design`.
pub(super) fn render(look: &Look, frame: Frame, design: Design) -> Vec<u8> {
    let design = &layout(design);
    let (width, height) = frame.size;
    let (w, h, unit) = (width as f32, height as f32, frame.full as f32);
    let caps = caps(design);
    let tints = Tints::new(look);
    let mut order: Vec<usize> = (0..caps.len()).collect();
    if !design.right_in_front {
        order.reverse();
    }
    let grounds: Vec<Linear> = (0..GROUNDS)
        .map(|i| ground(look, i as f32 / (GROUNDS - 1) as f32))
        .collect();
    let pixel = 1.0 / unit;
    let corner = {
        let aspect = SHIPPED.0 as f32 / SHIPPED.1 as f32;
        (aspect * aspect + 1.0).sqrt() / 2.0
    };
    let mut out = vec![0u8; width as usize * height as usize * 3];
    let threads = threads();
    let rows_per = (height as usize).div_ceil(threads * 8).max(1);
    let bands: Vec<(usize, &mut [u8])> = out
        .chunks_mut(rows_per * width as usize * 3)
        .enumerate()
        .collect();
    let next = Mutex::new(bands.into_iter());
    thread::scope(|scope| {
        for _ in 0..threads {
            let (caps, order, grounds, next, tints) = (&caps, &order, &grounds, &next, &tints);
            let take = move || next.lock().map(|mut bands| bands.next()).ok().flatten();
            scope.spawn(move || {
                while let Some((band, chunk)) = take() {
                    for (r, line) in chunk.chunks_mut(width as usize * 3).enumerate() {
                        let y = (band * rows_per + r) as u32;
                        for x in 0..width {
                            let p = (
                                (x as f32 + 0.5 - w / 2.0) / unit,
                                (y as f32 + 0.5 - h / 2.0) / unit,
                            );
                            let out = (p.0 * p.0 + p.1 * p.1).sqrt() / corner;
                            let under =
                                grounds[((out * (GROUNDS - 1) as f32) as usize).min(GROUNDS - 1)];
                            let (color, glassy) =
                                shade(look, design, caps, order, tints, under, p, pixel);
                            let mut shown = color.map(shoulder);
                            if glassy {
                                shown = held(shown, look.cap * HELD);
                            }
                            for (c, value) in shown.iter().enumerate() {
                                let dither =
                                    noise(x, y, c as u32) + noise(x, y, c as u32 + 3) - 1.0;
                                let v = srgb(*value) * 255.0 + dither;
                                line[x as usize * 3 + c] = v.round().clamp(0.0, 255.0) as u8;
                            }
                        }
                    }
                }
            });
        }
    });
    out
}

#[allow(clippy::too_many_arguments)]
fn shade(
    look: &Look,
    design: &Layout,
    caps: &[Cap],
    order: &[usize],
    tints: &Tints,
    under: Linear,
    p: Point,
    pixel: f32,
) -> (Linear, bool) {
    let mut color = under;
    let mut glassy = false;
    let near =
        |c: &Cap| p.0 >= c.reach[0] && p.1 >= c.reach[1] && p.0 <= c.reach[2] && p.1 <= c.reach[3];
    // On a light ground, every capsule's shadow first, away from the light.
    if look.light {
        for c in caps.iter().filter(|c| near(c)) {
            let off = 0.035 * c.radius / 0.125;
            let at = (p.0 + design.light.0 * off, p.1 + design.light.1 * off * 1.4);
            let (d, _, _) = capsule(at, c.top, c.foot, c.radius);
            let soft = 0.022;
            let shade =
                0.55 * smoothstep(soft, -soft, d) + 0.45 * (-d.max(0.0) / (2.2 * soft)).exp();
            if shade > 1e-4 {
                let v = ((p.1 - c.y0) / c.tall).clamp(0.0, 1.0);
                let tint = tints.at(c.t + design.hue_span * (v - 0.5));
                let through = scale(deeper(tint, 0.7), 0.82);
                color = mix(color, times(color, through), 0.42 * shade.min(1.0));
            }
        }
    }
    for &i in order {
        let c = &caps[i];
        if !near(c) {
            continue;
        }
        let (front, fx, fy) = capsule(p, c.top, c.foot, c.radius);
        let (back, bx, by) = capsule(p, c.back_top, c.back_foot, c.radius);
        let body = front.min(back);
        let v = (p.1 - c.y0) / c.tall;
        let u = ((p.0 - c.x) / c.radius).clamp(-1.0, 1.0);
        let t = c.t + design.hue_span * (v.clamp(0.0, 1.0) - 0.5);
        let tint = tints.at(t);
        let pale = mix([1.0; 3], tint, 0.3);
        if body > 0.0 && !look.light {
            // The halo: a soft light round the glass, paler and stronger
            // where the light inside is.
            let k = 0.07 * (-body / 0.0035).exp() + 0.016 * (-body / 0.018).exp();
            let strength = 0.25 + 0.75 * (1.0 - v.clamp(0.0, 1.0)).powi(2);
            let light = mix(pale, tint, 0.55);
            color = add(color, scale(light, k * strength));
        }
        let covered = cover(body, pixel);
        // The rims: the front face's outline and the back face's where it
        // shows, crisp lines of light in the slab's own hue, white-hot where
        // they face the light; and a soft glow round each.
        let rim_w = RIM;
        let lit = |nx: f32, ny: f32| (nx * design.light.0 + ny * design.light.1).max(0.0);
        let facing = lit(fx, fy).powf(1.5);
        let facing_back = lit(bx, by).powf(1.5);
        let floor = if look.light { 0.55 } else { 0.4 };
        let rim = (line(front + rim_w, rim_w, pixel)
            + 0.18 * line(front + rim_w, 5.0 * rim_w, pixel))
            * (floor + 2.0 * facing);
        let showing = smoothstep(-rim_w, rim_w * 2.0, front);
        let back_rim = (line(back + rim_w, rim_w, pixel)
            + 0.18 * line(back + rim_w, 5.0 * rim_w, pixel))
            * (floor + 2.2 * facing_back)
            * showing;
        if covered <= 0.0 && rim + back_rim < 1e-4 {
            continue;
        }
        // A muted palette's rims are held to its colors as its glass is.
        glassy = glassy || covered > 0.0 || rim + back_rim > 1e-3;
        let hue_of = |k: f32| {
            let c = deeper(tints.at(t + 0.05), 0.55);
            let most = c[0].max(c[1]).max(c[2]).max(1e-4);
            mix(scale(c, 1.0 / most), [1.0; 3], 0.5 * k * k)
        };
        let rim_color = hue_of(facing.min(1.0));
        let back_rim_color = hue_of(facing_back.min(1.0));

        // Toward the outline, the glass shows its light from higher up, as
        // its rounded edge bends it, and more of it on the side the light
        // outside is.
        let edge = (1.0 + front / (0.5 * c.radius)).clamp(0.0, 1.0).powi(2);
        let lit_side = lit(fx, fy);
        let seen_v = v - 0.1 * edge * (0.4 + 0.6 * lit_side) - 0.05 * u * u + design.lean * u;
        // Caustics along the inner foot: a few soft streaks of colored light
        // on its curve, each its own length, place and brightness, brighter
        // away from the light.
        let foot_c = c.foot;
        let (gx, gy) = (p.0 - foot_c.0, p.1 - foot_c.1);
        let rho = (gx * gx + gy * gy).sqrt() / c.radius;
        let theta = gx.atan2(gy);
        let mut glint = [0.0f32; 3];
        if covered > 0.0 && front < 0.0 && v > 0.55 {
            for k in 0..4u32 {
                let r = |n: u32| noise(i as u32 * 7 + 11, k, n);
                let at = 0.52 + 0.4 * r(0);
                // Spread round the curve, a quarter each, from one side up
                // to the other.
                let angle = ((k as f32 + 0.2 + 0.6 * r(1)) / 4.0 * 2.0 - 1.0) * 1.45;
                let length = 0.14 + 0.24 * r(2);
                let width = (0.001 + 0.0026 * r(3)) * c.radius / 0.125;
                let away =
                    (-(angle.sin() * design.light.0 + angle.cos() * design.light.1)).max(0.0);
                let bright = (0.3 + 0.7 * r(4)) * (0.35 + 0.65 * away);
                let along = (-((theta - angle) / length).powi(2)).exp();
                let across = (rho - at) * c.radius;
                let k_light = bright
                    * along
                    * (line(across, width, pixel) + 0.22 * line(across, 4.0 * width, pixel));
                if k_light > 1e-4 {
                    let hue = deeper(tints.at(t + 0.08 + 0.2 * r(5)), 0.6);
                    let most = hue[0].max(hue[1]).max(hue[2]).max(1e-4);
                    let color = mix(scale(hue, 1.0 / most), [1.0; 3], 0.12);
                    glint = add(glint, scale(color, k_light));
                }
            }
        }

        let glass = if look.light {
            let through = passing(tint, seen_v);
            let mut g = times(color, through);
            // A little light near the top, from inside.
            g = add(g, scale(pale, 0.1 * (1.0 - seen_v.clamp(0.0, 1.0)).powi(4)));
            g = add(g, scale(glint, 0.5));
            g = add(g, scale(pale, 0.1 * edge * lit_side));
            if front >= 0.0 {
                // The side: more glass, at a slant, lit on the side the
                // light is.
                let wall = times(color, deeper(passing(tint, v - 0.1), 1.5));
                let wall = add(
                    wall,
                    scale(mix([1.0; 3], tint, 0.5), 0.12 + 0.3 * facing_back),
                );
                let f = cover(front, pixel);
                g = mix(wall, g, f);
            }
            g
        } else {
            let lit = scale(
                inside(tint, seen_v),
                1.0 + 0.15 * u * design.light.0.signum() * design.light.0.abs().sqrt(),
            );
            // Below the color the glass is clear: what is behind shows
            // through it more.
            let clear = 0.28 + 0.32 * smoothstep(0.45, 0.8, v);
            let through = scale(times(color, deeper(tint, 0.9)), clear);
            let mut g = add(lit, through);
            g = add(g, scale(pale, 0.05 * edge * lit_side));
            g = add(g, scale(glint, 1.6));
            if front >= 0.0 {
                // The side, the slab's thickness on the side the light is:
                // bright glass in its hue, paler at the top, deeper and
                // still lit at the foot.
                let side_tint = tints.at(t + 0.06);
                let vv = v.clamp(0.0, 1.0);
                let wall = scale(deeper(side_tint, 0.45 + 1.1 * vv), 0.6 - 0.22 * vv);
                let wall = add(
                    wall,
                    scale(mix([1.0; 3], side_tint, 0.45), 0.08 + 0.35 * facing_back),
                );
                let wall = add(wall, scale(times(color, deeper(tint, 1.0)), 0.3));
                let f = cover(front, pixel);
                g = mix(wall, g, f);
            }
            g
        };
        color = mix(color, glass, covered);
        color = add(color, scale(rim_color, rim));
        color = add(color, scale(back_rim_color, back_rim));
        if look.light {
            // A dark line on the side away from the light keeps the edge
            // from melting into a pale ground.
            let shadow_side = 1.0 - facing.min(1.0);
            color = scale(
                color,
                1.0 - 0.18 * line(front - 0.3 * rim_w, rim_w, pixel) * shadow_side,
            );
        }
    }
    (color, glassy)
}
