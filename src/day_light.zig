// The light of the time of day, resolved on the CPU once a frame from where
// the sun and the moon stand: the one directional light that shades and casts
// the shadow, the two colours of the ambient hemisphere, the sky's gradient
// and the fog. The frame reads the result as a handful of colours and does no
// work of its own for the time of day.
//
// The colours come from a palette of keys, each the whole set at one solar
// elevation, blended between the two keys around the sun's height. The
// morning and the evening have keys of their own, because a sunrise and a
// sunset at the same height are not the same light. The application owns the
// palette and the sky's geometry (its clock, latitude and the moon's orbit);
// this file owns only the blend and the change of light between sun and moon.
//
// One shadow map serves both lights, so they never shine together. The sun's
// direct term fades out across the horizon, the moon's fades in further below
// it, and between the two neither shines: that is where a frame re-bakes the
// map for the incoming light, unseen. `source` names which light the map has
// to be baked for, and changes only where both direct terms are zero.

const std = @import("std");
const resources = @import("lenore-resources");

const Vec3 = resources.Vec3;

pub const DayLightError = error{
    // A palette with no keys for the morning or the evening.
    EmptyPalette,
    // A key's elevations are not strictly increasing, or not finite.
    UnorderedKeys,
    // A colour or density is negative or not finite. Both come from content.
    InvalidColour,
    // A fade's lower edge is not below its upper one, or not finite.
    InvalidFade,
};

// Everything the time of day sets, at one solar elevation. Linear RGB in the
// frame's own scale: a surface's diffuse light is `albedo x (ambient + direct
// x N.L)` with no further division by pi.
pub const Key = struct {
    // Radians above the horizon, negative below it.
    elevation: f32,
    // The sun's direct light on a surface facing it.
    sun: Vec3,
    // The ambient light from the upper and the lower hemisphere.
    ambient_sky: Vec3,
    ambient_ground: Vec3,
    // The background's colour straight up and at the horizon.
    zenith: Vec3,
    horizon: Vec3,
    fog: Vec3,
    // Extinction per metre at the fog's reference height.
    fog_density: f32,
};

// An edge from `low` to `high` radians, smoothstepped.
pub const Fade = struct {
    low: f32,
    high: f32,

    fn at(self: Fade, value: f32) f32 {
        const t = std.math.clamp((value - self.low) / (self.high - self.low), 0, 1);
        return t * t * (3 - 2 * t);
    }
};

pub const Palette = struct {
    // Ordered by elevation, lowest first. The colours hold flat past either
    // end.
    morning: []const Key,
    evening: []const Key,
    // The moon's direct light on a surface facing it, full and high.
    moon: Vec3,
    // What the moon adds to the upper ambient hemisphere at full and high: the
    // light a moonlit sky and ground scatter onto a surface the direct term
    // misses, which keeps a moonlit night's shade readable without a bright
    // direct light.
    moon_fill: Vec3,
    // The sun's direct term over solar elevation.
    sun_fade: Fade = .{ .low = degrees(-2), .high = degrees(2) },
    // The moon's direct term over solar elevation, falling as the sun rises:
    // full below `low`, gone above `high`. Its `high` at or below the sun
    // fade's `low` keeps the two from shining together.
    moon_after_sun: Fade = .{ .low = degrees(-6), .high = degrees(-2) },
    // The moon's direct term over its own elevation.
    moon_rise: Fade = .{ .low = 0, .high = degrees(5) },

    pub fn validate(self: Palette) DayLightError!void {
        for ([_][]const Key{ self.morning, self.evening }) |keys| {
            if (keys.len == 0) return error.EmptyPalette;
            for (keys, 0..) |key, index| {
                if (!std.math.isFinite(key.elevation)) return error.UnorderedKeys;
                if (index > 0 and !(key.elevation > keys[index - 1].elevation)) return error.UnorderedKeys;
                for ([_]Vec3{ key.sun, key.ambient_sky, key.ambient_ground, key.zenith, key.horizon, key.fog }) |colour| try checkColour(colour);
                if (!(key.fog_density >= 0) or !std.math.isFinite(key.fog_density)) return error.InvalidColour;
            }
        }
        try checkColour(self.moon);
        try checkColour(self.moon_fill);
        for ([_]Fade{ self.sun_fade, self.moon_after_sun, self.moon_rise }) |fade| {
            if (!std.math.isFinite(fade.low) or !std.math.isFinite(fade.high) or !(fade.low < fade.high)) return error.InvalidFade;
        }
        if (self.moon_after_sun.high > self.sun_fade.low) return error.InvalidFade;
    }
};

// Where the sky's lights stand this frame, from the application's clock.
pub const Sky = struct {
    // Unit vectors from the ground toward each, +Y up.
    sun: Vec3,
    moon: Vec3,
    // The moon's brightness against full, from its phase, in [0, 1].
    moon_light: f32,
    // Whether the sun is climbing: the morning's keys, else the evening's.
    morning: bool,
};

pub const Source = enum { none, sun, moon };

pub const DayLight = struct {
    // Which light shades surfaces and casts the shadow.
    source: Source,
    // Unit, toward the source. Zero for `none`.
    toward: Vec3,
    // The source's direct light on a surface facing it, fades applied.
    direct: Vec3,
    ambient_sky: Vec3,
    ambient_ground: Vec3,
    zenith: Vec3,
    horizon: Vec3,
    fog: Vec3,
    fog_density: f32,
};

// The day's light for `sky` under a palette `validate` accepted.
pub fn resolve(palette: Palette, sky: Sky) DayLight {
    const sun_elevation = elevationOf(sky.sun);
    const keys = if (sky.morning) palette.morning else palette.evening;
    const key = blend(keys, sun_elevation);

    const sun_share = palette.sun_fade.at(sun_elevation);
    const moon_share = (1 - palette.moon_after_sun.at(sun_elevation)) *
        palette.moon_rise.at(elevationOf(sky.moon)) *
        std.math.clamp(sky.moon_light, 0, 1);

    // The sun wins wherever it has any share at all; validation keeps the
    // moon's share zero there.
    const source: Source = if (sun_share > 0) .sun else if (moon_share > 0) .moon else .none;
    const moon_ambient = palette.moon_fill * @as(Vec3, @splat(moon_share));
    return .{
        .source = source,
        .toward = switch (source) {
            .sun => sky.sun,
            .moon => sky.moon,
            .none => @splat(0),
        },
        .direct = switch (source) {
            .sun => key.sun * @as(Vec3, @splat(sun_share)),
            .moon => palette.moon * @as(Vec3, @splat(moon_share)),
            .none => @splat(0),
        },
        .ambient_sky = key.ambient_sky + moon_ambient,
        .ambient_ground = key.ambient_ground,
        .zenith = key.zenith,
        .horizon = key.horizon,
        .fog = key.fog,
        .fog_density = key.fog_density,
    };
}

// The keys around `elevation`, smoothstepped; flat past either end.
fn blend(keys: []const Key, elevation: f32) Key {
    if (elevation <= keys[0].elevation) return keys[0];
    for (keys[1..], 1..) |upper, index| {
        if (elevation > upper.elevation) continue;
        const lower = keys[index - 1];
        const t = (elevation - lower.elevation) / (upper.elevation - lower.elevation);
        const s = t * t * (3 - 2 * t);
        return .{
            .elevation = elevation,
            .sun = mix(lower.sun, upper.sun, s),
            .ambient_sky = mix(lower.ambient_sky, upper.ambient_sky, s),
            .ambient_ground = mix(lower.ambient_ground, upper.ambient_ground, s),
            .zenith = mix(lower.zenith, upper.zenith, s),
            .horizon = mix(lower.horizon, upper.horizon, s),
            .fog = mix(lower.fog, upper.fog, s),
            .fog_density = std.math.lerp(lower.fog_density, upper.fog_density, s),
        };
    }
    return keys[keys.len - 1];
}

fn mix(a: Vec3, b: Vec3, t: f32) Vec3 {
    return a + (b - a) * @as(Vec3, @splat(t));
}

fn elevationOf(toward: Vec3) f32 {
    return std.math.asin(std.math.clamp(toward[1], -1, 1));
}

fn checkColour(colour: Vec3) DayLightError!void {
    inline for (0..3) |channel| {
        if (!(colour[channel] >= 0) or !std.math.isFinite(colour[channel])) return error.InvalidColour;
    }
}

fn degrees(value: f32) f32 {
    return value * std.math.pi / 180.0;
}
