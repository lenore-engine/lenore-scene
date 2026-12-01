// The star field and the diffuse map baked into a cube in the catalogue's
// frame, so the background reads one texel where the engine's `sky.slang`
// walks a cell's stars per pixel (2.7 ms looking up at 2560 x 1600 on a Radeon
// 780M).
//
// Each star is `sky.slang`'s Gaussian of unit angular integral, at a fixed
// angular width: three quarters of a texel at a face's centre, about one
// pixel at 1600 rows and 70 degrees. Evaluated at texel centres from the same
// continuous function on every face, a star on a seam is drawn by both faces
// without a second normalisation. The air mass is the background's: it
// depends on the world's up, not the catalogue's.
const std = @import("std");
const stars = @import("stars.zig");

pub const Gains = struct {
    // A star's irradiance on a facing surface per unit flux.
    star: f32,
    // The diffuse map's radiance per unit texel.
    map: f32,
};

pub const Map = struct {
    // Equirectangular: u = RA / 2pi wrapped, v = 0.5 - Dec / pi.
    texels: []const [4]f16,
    width: u32,
    height: u32,
};

// `out` holds six faces of `extent` squared texels, Vulkan's face order, as
// E5B9G9R9.
pub fn bake(gpa: std.mem.Allocator, out: []u32, extent: u32, source: []const stars.Star, map: Map, gains: Gains) !void {
    if (extent < 16) return error.InvalidExtent;
    const face_texels = @as(usize, extent) * extent;
    if (out.len != 6 * face_texels) return error.WrongLength;
    if (map.texels.len != @as(usize, map.width) * map.height or map.width == 0 or map.height == 0) return error.InvalidMap;
    if (!(gains.star >= 0) or !(gains.map >= 0)) return error.InvalidGain;

    const face = try gpa.alloc([3]f32, face_texels);
    defer gpa.free(face);
    const texel_angle = 2.0 / @as(f64, @floatFromInt(extent));
    const sigma = 0.75 * texel_angle;
    const norm = 1.0 / (2.0 * std.math.pi * sigma * sigma);
    const span: i64 = 4;
    for (0..6) |f| {
        const face_index: u32 = @intCast(f);
        for (0..extent) |y| for (0..extent) |x| {
            const d = direction(face_index, x, y, extent);
            face[y * extent + x] = mapSample(map, d) * @as(@Vector(3, f32), @splat(gains.map));
        };
        for (source) |star| {
            const at = project(star.direction, face_index) orelse continue;
            const cx: i64 = @intFromFloat(@floor(at[0] * @as(f64, @floatFromInt(extent))));
            const cy: i64 = @intFromFloat(@floor(at[1] * @as(f64, @floatFromInt(extent))));
            var y = cy - span;
            while (y <= cy + span) : (y += 1) {
                if (y < 0 or y >= extent) continue;
                var x = cx - span;
                while (x <= cx + span) : (x += 1) {
                    if (x < 0 or x >= extent) continue;
                    const d = direction(face_index, @intCast(x), @intCast(y), extent);
                    const c = dot(d, star.direction);
                    if (c <= 0) continue;
                    const s = length(cross(d, star.direction));
                    const a = std.math.atan2(s, c);
                    const w: f32 = @floatCast(gains.star * norm * @exp(-a * a / (2 * sigma * sigma)));
                    const texel = &face[@as(usize, @intCast(y)) * extent + @as(usize, @intCast(x))];
                    for (texel, star.flux) |*channel, flux| channel.* += w * flux;
                }
            }
        }
        for (face, out[f * face_texels ..][0..face_texels]) |colour, *texel| texel.* = packRgb9e5(colour);
    }
}

// Vulkan's cube coordinates, so a texel's centre and a star's place agree
// with the sampler's face selection: (s, t) in [0, 1] on the face.
fn project(d: [3]f32, face: u32) ?[2]f64 {
    const x: f64 = d[0];
    const y: f64 = d[1];
    const z: f64 = d[2];
    const st: [3]f64 = switch (face) {
        0 => .{ -z, -y, x },
        1 => .{ z, -y, -x },
        2 => .{ x, z, y },
        3 => .{ x, -z, -y },
        4 => .{ x, -y, z },
        else => .{ -x, -y, -z },
    };
    // A star a few texels past the face's edge still reaches into it.
    if (st[2] <= 0) return null;
    const s = (st[0] / st[2] + 1) / 2;
    const t = (st[1] / st[2] + 1) / 2;
    if (s < -0.01 or s > 1.01 or t < -0.01 or t > 1.01) return null;
    return .{ s, t };
}

fn direction(face: u32, x: usize, y: usize, extent: u32) [3]f64 {
    const n: f64 = @floatFromInt(extent);
    const s = 2 * (@as(f64, @floatFromInt(x)) + 0.5) / n - 1;
    const t = 2 * (@as(f64, @floatFromInt(y)) + 0.5) / n - 1;
    const v: [3]f64 = switch (face) {
        0 => .{ 1, -t, -s },
        1 => .{ -1, -t, s },
        2 => .{ s, 1, t },
        3 => .{ s, -1, -t },
        4 => .{ s, -t, 1 },
        else => .{ -s, -t, -1 },
    };
    const l = @sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]);
    return .{ v[0] / l, v[1] / l, v[2] / l };
}

// Bilinear, repeating in RA and clamped in Dec, as `sky.slang` samples it.
fn mapSample(map: Map, d: [3]f64) @Vector(3, f32) {
    const u = @mod(std.math.atan2(d[1], d[0]) / (2 * std.math.pi), 1.0);
    const v = 0.5 - std.math.asin(std.math.clamp(d[2], -1, 1)) / std.math.pi;
    const fx = u * @as(f64, @floatFromInt(map.width)) - 0.5;
    const fy = std.math.clamp(v * @as(f64, @floatFromInt(map.height)) - 0.5, 0, @as(f64, @floatFromInt(map.height - 1)));
    const x0f = @floor(fx);
    const y0f = @floor(fy);
    const ax: f32 = @floatCast(fx - x0f);
    const ay: f32 = @floatCast(fy - y0f);
    const w: i64 = map.width;
    const x0: usize = @intCast(@mod(@as(i64, @intFromFloat(x0f)), w));
    const x1: usize = @intCast(@mod(@as(i64, @intFromFloat(x0f)) + 1, w));
    const y0: usize = @intFromFloat(y0f);
    const y1: usize = @min(y0 + 1, map.height - 1);
    const row0 = y0 * map.width;
    const row1 = y1 * map.width;
    const top = mix(rgb(map.texels[row0 + x0]), rgb(map.texels[row0 + x1]), ax);
    const bottom = mix(rgb(map.texels[row1 + x0]), rgb(map.texels[row1 + x1]), ax);
    return mix(top, bottom, ay);
}

fn rgb(t: [4]f16) @Vector(3, f32) {
    return .{ t[0], t[1], t[2] };
}

fn mix(a: @Vector(3, f32), b: @Vector(3, f32), t: f32) @Vector(3, f32) {
    return a + (b - a) * @as(@Vector(3, f32), @splat(t));
}

fn dot(a: [3]f64, b: [3]f32) f64 {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}

fn cross(a: [3]f64, b: [3]f32) [3]f64 {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}

fn length(a: [3]f64) f64 {
    return @sqrt(a[0] * a[0] + a[1] * a[1] + a[2] * a[2]);
}

// VK_FORMAT_E5B9G9R9_UFLOAT_PACK32, as the Vulkan specification's "Shared
// Exponent Format Conversion": nine-bit mantissas over one five-bit exponent
// with bias 15, red in the low bits.
pub fn packRgb9e5(colour: [3]f32) u32 {
    const max_value: f32 = 65408; // (2^9 - 1) / 2^9 * 2^16
    const r = std.math.clamp(colour[0], 0, max_value);
    const g = std.math.clamp(colour[1], 0, max_value);
    const b = std.math.clamp(colour[2], 0, max_value);
    const largest = @max(r, @max(g, b));
    if (!(largest > 0)) return 0;
    var exponent: i32 = @max(-16, @as(i32, @intFromFloat(@floor(std.math.log2(largest))))) + 1 + 15;
    var scale = std.math.pow(f32, 2, @as(f32, @floatFromInt(exponent - 15 - 9)));
    if (@as(i32, @intFromFloat(@floor(largest / scale + 0.5))) == 512) {
        exponent += 1;
        scale *= 2;
    }
    const rm: u32 = @intFromFloat(@floor(r / scale + 0.5));
    const gm: u32 = @intFromFloat(@floor(g / scale + 0.5));
    const bm: u32 = @intFromFloat(@floor(b / scale + 0.5));
    return rm | (gm << 9) | (bm << 18) | (@as(u32, @intCast(exponent)) << 27);
}
