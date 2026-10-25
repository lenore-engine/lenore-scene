const std = @import("std");
const scene = @import("lenore-scene");
const stars = scene.stars;
const t = std.testing;
fn make(d: [3]f32) scene.Star {
    return .{ .direction = d, .flux = .{ 1, 2, 3 } };
}
fn contains(field: stars.Field, cell: u32, star: scene.Star) bool {
    for (field.stars[field.offsets[cell]..field.offsets[cell + 1]]) |s| if (std.meta.eql(s, star)) return true;
    return false;
}
test "cube axes and corners follow Vulkan with deterministic ties" {
    const axes = [_][3]f32{ .{ 1, 0, 0 }, .{ -1, 0, 0 }, .{ 0, 1, 0 }, .{ 0, -1, 0 }, .{ 0, 0, 1 }, .{ 0, 0, -1 } };
    for (axes, 0..) |axis, i| try t.expectEqual(@as(u32, @intCast(i)) * 16 + 10, stars.cellOf(axis, 4));
    try t.expectEqual(@as(u32, 0), stars.cellOf(.{ 1, 1, 1 }, 4));
    try t.expectEqual(@as(u32, 19), stars.cellOf(.{ -1, 1, 1 }, 4));
    try t.expectEqual(@as(u32, 15), stars.cellOf(.{ 1, -1, -1 }, 4));
    try t.expectEqual(@as(u32, 46), stars.cellOf(.{ 0, 1, 1 }, 4));
    try t.expectEqual(@as(usize, 32), @sizeOf(scene.Star));
}
test "own cells, edge reach, corner faces, monotone offsets" {
    const reach: f32 = 0.01;
    const a = 0.9 * reach;
    const corner = 1 / @sqrt(@as(f32, 3));
    const source = [_]scene.Star{ make(.{ @cos(a), 0, @sin(a) }), make(.{ corner, corner, corner }), make(.{ 0, 0, -1 }) };
    var field = try stars.build(t.allocator, &source, 64, reach);
    defer field.deinit(t.allocator);
    for (source) |star| try t.expect(contains(field, stars.cellOf(star.direction, 64), star));
    try t.expect(contains(field, stars.cellOf(.{ @cos(a), 0, -@sin(a) }, 64), source[0]));
    var faces: [6]bool = @splat(false);
    for (0..6 * 64 * 64) |c| {
        try t.expect(field.offsets[c] <= field.offsets[c + 1]);
        if (contains(field, @intCast(c), source[1])) faces[c / (64 * 64)] = true;
    }
    try t.expectEqualDeep([6]bool{ true, false, true, false, true, false }, faces);
    try t.expectEqual(field.stars.len, field.offsets[field.offsets.len - 1]);
}
test "invalid fields fail with errors" {
    try t.expectError(error.InvalidCellsPerFace, stars.build(t.allocator, &.{}, 0, 0.01));
    try t.expectError(error.InvalidCellsPerFace, stars.build(t.allocator, &.{}, 513, 0.01));
    for ([_]f32{ 0, -1, 0.11, std.math.nan(f32), std.math.inf(f32) }) |reach| try t.expectError(error.InvalidReach, stars.build(t.allocator, &.{}, 64, reach));
    try t.expectError(error.InvalidDirection, stars.build(t.allocator, &.{make(.{ 0, 0, 0 })}, 64, 0.01));
    try t.expectError(error.InvalidDirection, stars.build(t.allocator, &.{make(.{ 1.002, 0, 0 })}, 64, 0.01));
    try t.expectError(error.InvalidDirection, stars.build(t.allocator, &.{make(.{ std.math.nan(f32), 0, 0 })}, 64, 0.01));
    for ([_]f32{ -1, std.math.nan(f32), std.math.inf(f32) }) |flux| {
        var bad = make(.{ 1, 0, 0 });
        bad.flux[1] = flux;
        try t.expectError(error.InvalidFlux, stars.build(t.allocator, &.{bad}, 64, 0.01));
    }
    var empty = try stars.build(t.allocator, &.{}, 1, 0.1);
    defer empty.deinit(t.allocator);
    try t.expectEqual(@as(usize, 7), empty.offsets.len);
    try t.expectEqual(@as(usize, 0), empty.stars.len);
}
