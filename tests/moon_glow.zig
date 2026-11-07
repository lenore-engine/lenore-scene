const std = @import("std");
const scene = @import("lenore-scene");
const glow = scene.moon_glow;
const t = std.testing;

fn texel(texels: []const [4]f16, x: usize, y: usize, z: usize) f32 {
    return texels[(z * glow.azimuths + y) * glow.angles + x][0];
}

fn baked() ![][4]f16 {
    const texels = try t.allocator.alloc([4]f16, glow.angles * glow.azimuths * glow.phases);
    errdefer t.allocator.free(texels);
    try glow.bake(texels, @sin(std.math.degreesToRadians(1.3)));
    return texels;
}

test "a full moon glows evenly round it, fading to nothing, and a new one not at all" {
    const texels = try baked();
    defer t.allocator.free(texels);
    const full = glow.phases - 1;
    try t.expectApproxEqRel(texel(texels, 20, 0, full), texel(texels, 20, glow.azimuths - 1, full), 0.02);
    try t.expect(texel(texels, 20, 0, full) > texel(texels, 60, 0, full));
    try t.expect(texel(texels, glow.angles - 1, 0, full) < 1.0e-5);
    try t.expectEqual(@as(f32, 0), texel(texels, 20, 0, 0));
}

test "a half moon glows more on its sunward side" {
    const texels = try baked();
    defer t.allocator.free(texels);
    const half = glow.phases / 2;
    try t.expect(texel(texels, 10, 0, half) > texel(texels, 10, glow.azimuths - 1, half));
}

test "a radius the table cannot hold is refused" {
    var one: [1][4]f16 = undefined;
    try t.expectError(error.InvalidRadius, glow.bake(&one, 0));
    try t.expectError(error.WrongLength, glow.bake(&one, 0.02));
}
