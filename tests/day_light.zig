const std = @import("std");
const res = @import("lenore-resources");
const scene = @import("lenore-scene");

const testing = std.testing;
const Key = scene.DayLightKey;
const Palette = scene.DayPalette;
const Sky = scene.DaySky;

const tolerance = 1e-5;

fn degrees(value: f32) f32 {
    return value * std.math.pi / 180.0;
}

// Toward a light standing at `elevation` degrees, due +X.
fn at(elevation: f32) res.Vec3 {
    const e = degrees(elevation);
    return .{ @cos(e), @sin(e), 0 };
}

fn grey(value: f32) res.Vec3 {
    return @splat(value);
}

fn key(elevation: f32, value: f32) Key {
    return .{
        .elevation = degrees(elevation),
        .sun = grey(value),
        .ambient_sky = grey(value),
        .ambient_ground = grey(value),
        .zenith = grey(value),
        .horizon = grey(value),
        .fog = grey(value),
        .fog_density = value,
    };
}

const morning = [_]Key{ key(-12, 0.0), key(0, 0.5), key(30, 1.0) };
const evening = [_]Key{ key(-12, 0.0), key(0, 0.25), key(30, 1.0) };

const palette: Palette = .{
    .morning = &morning,
    .evening = &evening,
    .moon = grey(0.003),
    .moon_fill = grey(0.01),
};

fn sky(sun: f32, moon: f32, morning_sky: bool) Sky {
    return .{ .sun = at(sun), .moon = at(moon), .moon_light = 1, .morning = morning_sky };
}

test "the palette in these tests is one validate accepts" {
    try palette.validate();
}

test "a key's colours hold flat past either end and blend between keys" {
    try testing.expectApproxEqAbs(@as(f32, 1.0), scene.resolveDayLight(palette, sky(60, -30, true)).zenith[0], tolerance);
    try testing.expectApproxEqAbs(@as(f32, 0.0), scene.resolveDayLight(palette, sky(-40, -30, true)).zenith[0], tolerance);
    // Halfway between 0 and 30 degrees the smoothstep is a half too.
    try testing.expectApproxEqAbs(@as(f32, 0.75), scene.resolveDayLight(palette, sky(15, -30, true)).zenith[0], 1e-4);
}

test "the morning and the evening read their own keys" {
    try testing.expectApproxEqAbs(@as(f32, 0.5), scene.resolveDayLight(palette, sky(0, -30, true)).horizon[0], tolerance);
    try testing.expectApproxEqAbs(@as(f32, 0.25), scene.resolveDayLight(palette, sky(0, -30, false)).horizon[0], tolerance);
}

test "the sun lights by day and its direct term is gone two degrees below the horizon" {
    const day = scene.resolveDayLight(palette, sky(30, 40, true));
    try testing.expectEqual(scene.DayLightSource.sun, day.source);
    try testing.expectApproxEqAbs(@as(f32, 1.0), day.direct[0], tolerance);
    try testing.expectApproxEqAbs(at(30)[1], day.toward[1], tolerance);
    const below = scene.resolveDayLight(palette, sky(-2.5, -30, true));
    try testing.expectEqual(scene.DayLightSource.none, below.source);
    try testing.expectEqual(@as(f32, 0), below.direct[0]);
}

test "the moon takes over only once the sun's term is gone, and rises from zero" {
    var sun: f32 = 3;
    var last_direct: f32 = 1;
    var saw_gap = false;
    while (sun > -10) : (sun -= 0.25) {
        const light = scene.resolveDayLight(palette, sky(sun, 40, false));
        switch (light.source) {
            .sun => try testing.expect(sun > -2),
            .none => saw_gap = true,
            .moon => {
                try testing.expect(saw_gap);
                try testing.expect(sun < -2);
            },
        }
        // Across the change of source the direct term passes through zero.
        if (light.source == .moon and last_direct == 0) try testing.expect(light.direct[0] < 0.001);
        last_direct = light.direct[0];
    }
    const night = scene.resolveDayLight(palette, sky(-30, 40, false));
    try testing.expectEqual(scene.DayLightSource.moon, night.source);
    try testing.expectApproxEqAbs(@as(f32, 0.003), night.direct[0], tolerance);
}

test "a moon below its horizon or dark gives no direct light and no fill" {
    const set = scene.resolveDayLight(palette, sky(-30, -5, false));
    try testing.expectEqual(scene.DayLightSource.none, set.source);
    try testing.expectApproxEqAbs(@as(f32, 0.0), set.ambient_sky[0], tolerance);
    var new_moon = sky(-30, 40, false);
    new_moon.moon_light = 0;
    try testing.expectEqual(scene.DayLightSource.none, scene.resolveDayLight(palette, new_moon).source);
}

test "the moon's fill lifts only the upper hemisphere" {
    const night = scene.resolveDayLight(palette, sky(-30, 40, false));
    try testing.expectApproxEqAbs(@as(f32, 0.01), night.ambient_sky[0], tolerance);
    try testing.expectApproxEqAbs(@as(f32, 0.0), night.ambient_ground[0], tolerance);
}

test "a palette from bad content is refused, not resolved" {
    var bad = palette;
    bad.morning = &.{};
    try testing.expectError(error.EmptyPalette, bad.validate());

    const unordered = [_]Key{ key(10, 0.5), key(0, 0.5) };
    bad = palette;
    bad.evening = &unordered;
    try testing.expectError(error.UnorderedKeys, bad.validate());

    bad = palette;
    bad.moon = .{ 0, -1, 0 };
    try testing.expectError(error.InvalidColour, bad.validate());

    bad = palette;
    bad.moon_after_sun = .{ .low = degrees(-6), .high = degrees(0) };
    try testing.expectError(error.InvalidFade, bad.validate());
}
