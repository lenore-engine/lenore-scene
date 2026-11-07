const std = @import("std");
const scene = @import("lenore-scene");

const testing = std.testing;
const palette = scene.palette;

test "white is OKLab's white and black its black" {
    // The post's table gives the D65 white as L 1, a 0, b 0, which sRGB white is.
    const white = palette.oklab(.{ 255, 255, 255 });
    try testing.expectApproxEqAbs(1.0, white[0], 1e-3);
    try testing.expectApproxEqAbs(0.0, white[1], 1e-3);
    try testing.expectApproxEqAbs(0.0, white[2], 1e-3);
    const black = palette.oklab(.{ 0, 0, 0 });
    for (black) |lane| try testing.expectEqual(0.0, lane);
}

test "greys have no hue and grow lighter in order" {
    var previous: f32 = -1;
    for ([_]u8{ 1, 30, 90, 128, 200, 254 }) |level| {
        const grey = palette.oklab(.{ level, level, level });
        try testing.expectApproxEqAbs(0.0, grey[1], 1e-3);
        try testing.expectApproxEqAbs(0.0, grey[2], 1e-3);
        try testing.expect(grey[0] > previous);
        previous = grey[0];
    }
}

test "the packed rows hold OKLab first and the display colour second, zero after the palette" {
    var texels: palette.Texels = undefined;
    try palette.pack(&.{ .{ 255, 255, 255 }, .{ 51, 102, 153 } }, &texels);
    try testing.expectApproxEqAbs(@as(f16, 1), texels[0][0], 1e-3);
    try testing.expectEqual(@as(f16, 1), texels[1][3]);
    try testing.expectApproxEqAbs(@as(f16, 0.2), texels[palette.capacity + 1][0], 1e-3);
    try testing.expectApproxEqAbs(@as(f16, 0.6), texels[palette.capacity + 1][2], 1e-3);
    for (texels[2..palette.capacity]) |texel| try testing.expectEqual([4]f16{ 0, 0, 0, 0 }, texel);
    for (texels[palette.capacity + 2 ..]) |texel| try testing.expectEqual([4]f16{ 0, 0, 0, 0 }, texel);
}

test "a palette with nothing in it or more than fits is refused" {
    var texels: palette.Texels = undefined;
    try testing.expectError(error.EmptyPalette, palette.pack(&.{}, &texels));
    const many: [palette.capacity + 1][3]u8 = @splat(.{ 0, 0, 0 });
    try testing.expectError(error.PaletteTooLarge, palette.pack(&many, &texels));
}
