// A palette for the output pass to map the picture onto: up to `capacity`
// display colours, each beside its OKLab coordinates, the space the pass
// measures nearness in. Converted here once, so the pass converts only the
// pixel and compares it against ready coordinates.
//
// OKLab after Björn Ottosson, "A perceptual color space for image processing",
// section "Converting from linear sRGB to Oklab".

const std = @import("std");

pub const capacity = 64;

pub const Error = error{ EmptyPalette, PaletteTooLarge };

// Two rows of `capacity` texels: OKLab (L, a, b, 1) on the first, the display
// colour (sRGB-encoded, in [0, 1], alpha 1) on the second. Texels past the
// palette are zero.
pub const Texels = [2 * capacity][4]f16;

pub fn pack(colours: []const [3]u8, out: *Texels) Error!void {
    if (colours.len == 0) return error.EmptyPalette;
    if (colours.len > capacity) return error.PaletteTooLarge;
    out.* = @splat(@splat(0));
    for (colours, 0..) |colour, index| {
        const lab = oklab(colour);
        out[index] = .{ @floatCast(lab[0]), @floatCast(lab[1]), @floatCast(lab[2]), 1 };
        out[capacity + index] = .{
            @floatCast(@as(f32, @floatFromInt(colour[0])) / 255),
            @floatCast(@as(f32, @floatFromInt(colour[1])) / 255),
            @floatCast(@as(f32, @floatFromInt(colour[2])) / 255),
            1,
        };
    }
}

pub fn oklab(srgb: [3]u8) [3]f32 {
    const r = decode(srgb[0]);
    const g = decode(srgb[1]);
    const b = decode(srgb[2]);
    const l = std.math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
    const m = std.math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
    const s = std.math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
    return .{
        0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
        1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
        0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
    };
}

// The sRGB transfer function's inverse, the one the output pass's
// `encodeChannel` is the forward of.
fn decode(channel: u8) f32 {
    const value = @as(f32, @floatFromInt(channel)) / 255;
    return if (value <= 0.04045) value / 12.92 else std.math.pow(f32, (value + 0.055) / 1.055, 2.4);
}
