const std = @import("std");
const scene = @import("lenore-scene");

const testing = std.testing;
const fog = scene.fog_volume;

const fall: fog.Volume = .{
    .centre = .{ 17, 1.85, -6.1 },
    .half = .{ 1.5, 1.85, 1 },
    .yaw = 0.25,
    .density = 1.6,
    .edge = 0.35,
    .flow = .{ 0, -2.5, 0 },
    .noise = 0.7,
    .noise_scale = 0.7,
};

test "a volume packs into four texels in the order the shader reads" {
    var texels: fog.Texels = undefined;
    var second = fall;
    second.falloff = 2;
    try fog.pack(&.{ fall, second }, &texels);
    try testing.expectEqual([4]f32{ 17, 1.85, -6.1, 0.25 }, texels[4]);
    try testing.expectEqual([4]f32{ 1.5, 1.85, 1, 1.6 }, texels[5]);
    try testing.expectEqual([4]f32{ 0, -2.5, 0, 0 }, texels[6]);
    try testing.expectEqual([4]f32{ 0.35, 2, 0.7, 0.7 }, texels[7]);
    for (texels[8..]) |texel| try testing.expectEqual([4]f32{ 0, 0, 0, 0 }, texel);
}

test "volumes past the capacity or with a bound broken are refused" {
    var texels: fog.Texels = undefined;
    const many: [fog.capacity + 1]fog.Volume = @splat(fall);
    try testing.expectError(error.TooManyVolumes, fog.pack(&many, &texels));

    var broken: [9]fog.Volume = @splat(fall);
    broken[0].half[1] = 0;
    broken[1].density = -1;
    broken[2].edge = 1.5;
    broken[3].falloff = -0.1;
    broken[4].noise = std.math.nan(f32);
    broken[5].noise_scale = 0;
    broken[6].centre[0] = std.math.inf(f32);
    broken[7].flow[2] = std.math.nan(f32);
    broken[8].yaw = std.math.inf(f32);
    for (broken) |volume| try testing.expectError(error.InvalidVolume, fog.pack(&.{volume}, &texels));

    try fog.pack(&.{}, &texels);
}
