const std = @import("std");
const scene = @import("lenore-scene");
const sky = scene.star_sky;
const t = std.testing;

fn unpack(p: u32) [3]f64 {
    const e: i32 = @intCast(p >> 27);
    const scale = std.math.pow(f64, 2, @as(f64, @floatFromInt(e - 15 - 9)));
    return .{ @as(f64, @floatFromInt(p & 511)) * scale, @as(f64, @floatFromInt((p >> 9) & 511)) * scale, @as(f64, @floatFromInt((p >> 18) & 511)) * scale };
}

test "shared exponent packing round trips within a mantissa step" {
    for ([_][3]f32{ .{ 1, 0.5, 0.25 }, .{ 0.003, 0.002, 0.001 }, .{ 40, 2, 0 } }) |c| {
        const back = unpack(sky.packRgb9e5(c));
        const largest = @max(c[0], @max(c[1], c[2]));
        for (c, back) |want, got| try t.expectApproxEqAbs(@as(f64, want), got, largest / 256);
    }
    try t.expectEqual(@as(u32, 0), sky.packRgb9e5(.{ 0, 0, 0 }));
}

// The face's texels' radiance times their solid angles, which for a star
// well inside one face is the star's irradiance.
fn faceSum(out: []const u32, face: usize, extent: u32) f64 {
    var sum: f64 = 0;
    for (0..extent) |y| for (0..extent) |x| {
        const r = unpack(out[face * extent * extent + y * extent + x])[0];
        const s = 2 * (@as(f64, @floatFromInt(x)) + 0.5) / @as(f64, @floatFromInt(extent)) - 1;
        const u = 2 * (@as(f64, @floatFromInt(y)) + 0.5) / @as(f64, @floatFromInt(extent)) - 1;
        const side = 2.0 / @as(f64, @floatFromInt(extent));
        sum += r * side * side / std.math.pow(f64, 1 + s * s + u * u, 1.5);
    };
    return sum;
}

test "a star's baked light sums to its irradiance on the face Vulkan picks for it" {
    const extent = 64;
    const out = try t.allocator.alloc(u32, 6 * extent * extent);
    defer t.allocator.free(out);
    const black: [4][4]f16 = @splat(.{ 0, 0, 0, 0 });
    const map: sky.Map = .{ .texels = &black, .width = 2, .height = 2 };
    // Faces +Z (4) and -X (1).
    for ([_]struct { d: [3]f32, face: usize }{
        .{ .d = .{ 0.0123, 0.0071, 0.99990 }, .face = 4 },
        .{ .d = .{ -0.99985, 0.0113, -0.0131 }, .face = 1 },
    }) |case| {
        const star: scene.Star = .{ .direction = case.d, .flux = .{ 1, 1, 1 } };
        try sky.bake(t.allocator, out, extent, &.{star}, map, .{ .star = 1, .map = 0 });
        try t.expectApproxEqRel(@as(f64, 1), faceSum(out, case.face, extent), 0.03);
    }
}

test "the diffuse map fills every texel at its gain" {
    const extent = 16;
    const out = try t.allocator.alloc(u32, 6 * extent * extent);
    defer t.allocator.free(out);
    const grey: [4][4]f16 = @splat(.{ 0.5, 0.5, 0.5, 1 });
    try sky.bake(t.allocator, out, extent, &.{}, .{ .texels = &grey, .width = 2, .height = 2 }, .{ .star = 1, .map = 2 });
    for (out) |p| try t.expectApproxEqAbs(@as(f64, 1), unpack(p)[1], 1.0 / 256.0);
}
