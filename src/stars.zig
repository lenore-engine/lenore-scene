const std = @import("std");
const V = @Vector(3, f64);

pub const Star = extern struct {
    direction: [3]f32,
    pad0: f32 = 0,
    flux: [3]f32,
    pad1: f32 = 0,
};

pub const Field = struct {
    cells_per_face: u32,
    offsets: []u32,
    stars: []Star,

    pub fn deinit(self: *Field, gpa: std.mem.Allocator) void {
        gpa.free(self.offsets);
        gpa.free(self.stars);
        self.* = undefined;
    }
};

// Vulkan cube selection, inverse of the atmosphere's cubeDirection. X wins
// ties, then Y, so host and shader agree even exactly on an edge.
pub fn cellOf(direction: [3]f32, n: u32) u32 {
    const x = direction[0];
    const y = direction[1];
    const z = direction[2];
    var face: u32 = undefined;
    var s: f32 = undefined;
    var t: f32 = undefined;
    if (@abs(x) >= @abs(y) and @abs(x) >= @abs(z)) {
        face = if (x >= 0) 0 else 1;
        s = (if (x >= 0) -z else z) / @abs(x);
        t = -y / @abs(x);
    } else if (@abs(y) >= @abs(z)) {
        face = if (y >= 0) 2 else 3;
        s = x / @abs(y);
        t = (if (y >= 0) z else -z) / @abs(y);
    } else {
        face = if (z >= 0) 4 else 5;
        s = (if (z >= 0) x else -x) / @abs(z);
        t = -y / @abs(z);
    }
    const a: u32 = @intFromFloat(@min(@floor((s + 1) * 0.5 * @as(f32, @floatFromInt(n))), @as(f32, @floatFromInt(n - 1))));
    const b: u32 = @intFromFloat(@min(@floor((t + 1) * 0.5 * @as(f32, @floatFromInt(n))), @as(f32, @floatFromInt(n - 1))));
    return face * n * n + b * n + a;
}

fn dot(a: V, b: V) f64 {
    return @reduce(.Add, a * b);
}
fn unit(a: V) V {
    return a / @as(V, @splat(@sqrt(dot(a, a))));
}
fn cross(a: V, b: V) V {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}
fn point(face: u32, s: f64, t: f64) V {
    return unit(switch (face) {
        0 => .{ 1, -t, -s },
        1 => .{ -1, -t, s },
        2 => .{ s, 1, t },
        3 => .{ s, -1, -t },
        4 => .{ s, -t, 1 },
        else => .{ -s, -t, -1 },
    });
}
fn touches(d: V, face: u32, x: u32, y: u32, n: u32, cosine: f64) bool {
    const step = 2.0 / @as(f64, @floatFromInt(n));
    const s = -1 + step * @as(f64, @floatFromInt(x));
    const t = -1 + step * @as(f64, @floatFromInt(y));
    const corners = [4]V{ point(face, s, t), point(face, s + step, t), point(face, s + step, t + step), point(face, s, t + step) };
    const middle = point(face, s + step * 0.5, t + step * 0.5);
    var inside = true;
    for (corners, 0..) |a, i| {
        const b = corners[(i + 1) % 4];
        const normal = unit(cross(a, b));
        if (dot(d, normal) * dot(middle, normal) < -1e-14) inside = false;
        if (dot(d, a) >= cosine - 1e-12) return true;
        const projection = d - normal * @as(V, @splat(dot(d, normal)));
        if (dot(projection, projection) < 1e-20) continue;
        const q = unit(projection);
        if (dot(cross(a, q), normal) >= -1e-12 and dot(cross(q, b), normal) >= -1e-12 and dot(d, q) >= cosine - 1e-12) return true;
    }
    return inside;
}

// Conservative projected bounds find candidates on all six faces; spherical
// quad interiors and great-circle edges give exact cap overlap. Unlike circle
// samples this also catches cells touched between samples and cube corners.
// Build work is O(stars * (1 + n * reach)^2); storage is O(n^2 + duplicates).
fn visit(star: Star, n: u32, reach: f32, offsets: []u32, output: ?[]Star) !void {
    const d = unit(.{ star.direction[0], star.direction[1], star.direction[2] });
    const r = @sin(@as(f64, reach));
    for (0..6) |f| {
        const face: u32 = @intCast(f);
        const axis: usize = f / 2;
        const components: [3]f64 = d;
        const normal = components[axis] * (if (f % 2 == 0) @as(f64, 1) else -1);
        if (normal < 1 / @sqrt(@as(f64, 3)) * @cos(@as(f64, reach)) - @sqrt(@as(f64, 2.0 / 3.0)) * r) continue;
        const st: [2]f64 = switch (face) {
            0 => .{ -d[2], -d[1] },
            1 => .{ d[2], -d[1] },
            2 => .{ d[0], d[2] },
            3 => .{ d[0], -d[2] },
            4 => .{ d[0], -d[1] },
            else => .{ -d[0], -d[1] },
        };
        var lo: [2]u32 = undefined;
        var hi: [2]u32 = undefined;
        for (st, 0..) |v, i| {
            const delta = r * (1 + @abs(v / normal)) / (normal - r);
            const scale = @as(f64, @floatFromInt(n)) * 0.5;
            lo[i] = @intFromFloat(@max(0, @min(@as(f64, @floatFromInt(n - 1)), @floor((v / normal - delta + 1) * scale))));
            hi[i] = @intFromFloat(@max(0, @min(@as(f64, @floatFromInt(n - 1)), @floor((v / normal + delta + 1) * scale))));
        }
        var y = lo[1];
        while (y <= hi[1]) : (y += 1) {
            var x = lo[0];
            while (x <= hi[0]) : (x += 1) {
                if (!touches(d, face, x, y, n, @cos(@as(f64, reach)))) continue;
                const cell = face * n * n + y * n + x;
                if (output) |out| out[offsets[cell]] = star;
                offsets[cell] = std.math.add(u32, offsets[cell], 1) catch return error.TooManyStars;
            }
        }
    }
}

pub fn build(gpa: std.mem.Allocator, source: []const Star, n: u32, reach: f32) !Field {
    if (source.len > std.math.maxInt(u32)) return error.TooManyStars;
    if (n < 1 or n > 512) return error.InvalidCellsPerFace;
    if (!std.math.isFinite(reach) or reach <= 0 or reach > 0.1) return error.InvalidReach;
    for (source) |star| {
        var length: f64 = 0;
        for (star.direction) |c| {
            if (!std.math.isFinite(c)) return error.InvalidDirection;
            length += @as(f64, c) * c;
        }
        if (@abs(@sqrt(length) - 1) > 1e-3) return error.InvalidDirection;
        for (star.flux) |c| if (!std.math.isFinite(c) or c < 0) return error.InvalidFlux;
    }
    const offsets = try gpa.alloc(u32, 6 * n * n + 1);
    errdefer gpa.free(offsets);
    @memset(offsets, 0);
    for (source) |star| try visit(star, n, reach, offsets, null);
    var sum: u32 = 0;
    for (offsets) |*offset| {
        const count = offset.*;
        offset.* = sum;
        sum = std.math.add(u32, sum, count) catch return error.TooManyStars;
    }
    const stars = try gpa.alloc(Star, sum);
    errdefer gpa.free(stars);
    const cursors = try gpa.dupe(u32, offsets);
    defer gpa.free(cursors);
    for (source) |star| try visit(star, n, reach, cursors, stars);
    return .{ .cells_per_face = n, .offsets = offsets, .stars = stars };
}
