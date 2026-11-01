const std = @import("std");
const zm = @import("zmath");
const res = @import("lenore-resources");
const scene = @import("lenore-scene");

const testing = std.testing;
const Aabb = res.Aabb;
const SunShadowFit = scene.SunShadowFit;
const SunCascades = scene.SunCascades;

// Ground as wide as the test stand's middle tier and 42 m deep, off the
// origin: wide and flat, as a terrain is.
const world: Aabb = .{ .min = .{ -247, -20, -252 }, .max = .{ 253, 22, 248 } };
const settings: scene.SunCascadeSettings = .{ .fine_size = 4096, .coarse_size = 2048 };

fn unit(v: [3]f32) res.Vec3 {
    const as_vector: res.Vec3 = v;
    return as_vector / @as(res.Vec3, @splat(@sqrt(@reduce(.Add, as_vector * as_vector))));
}

const sun = unit(.{ 0.4, 0.7, -0.3 });

fn clipOf(fit: SunShadowFit, point: res.Vec3) zm.Vec {
    return zm.mul(zm.f32x4(point[0], point[1], point[2], 1), fit.view_proj);
}

fn sameMatrix(a: zm.Mat, b: zm.Mat) bool {
    for (0..4) |row| {
        if (@reduce(.Or, a[row] != b[row])) return false;
    }
    return true;
}

test "a cascade covers its square across the rays and the scene's column along them" {
    const at: res.Vec3 = .{ 40, 2, 15 };
    const fit = try SunShadowFit.computeCascade(world, sun, 4096, 24, at);
    const at_clip = clipOf(fit, at);
    // Snapped, so the camera is within half a texel of the middle.
    try testing.expect(@abs(at_clip[0]) * fit.lateral_span / 2 <= fit.texel_world_size);
    try testing.expect(@abs(at_clip[1]) * fit.lateral_span / 2 <= fit.texel_world_size);
    // A point 11.9 m across the rays stays inside; the margin is two texels.
    const across = unit(zm.vecToArr3(zm.cross3(zm.f32x4(sun[0], sun[1], sun[2], 0), zm.f32x4(0, 1, 0, 0))));
    const inside = clipOf(fit, at + across * @as(res.Vec3, @splat(11.9)));
    try testing.expect(@abs(inside[0]) < 1 and @abs(inside[1]) < 1);
    const outside = clipOf(fit, at + across * @as(res.Vec3, @splat(12.5)));
    try testing.expect(@abs(outside[0]) > 1 or @abs(outside[1]) > 1);
    // The ground's top and bottom under every corner of the square lie in the
    // depth range: whatever in the box can cast into the square, and whatever
    // there receives.
    const ray = zm.f32x4(sun[0], sun[1], sun[2], 0);
    const other = unit(zm.vecToArr3(zm.cross3(ray, zm.f32x4(across[0], across[1], across[2], 0))));
    for ([_]f32{ -11.9, 11.9 }) |a| for ([_]f32{ -11.9, 11.9 }) |b| {
        const corner = at + across * @as(res.Vec3, @splat(a)) + other * @as(res.Vec3, @splat(b));
        for ([_]f32{ world.min[1], world.max[1] }) |height| {
            const point = corner + sun * @as(res.Vec3, @splat((height - corner[1]) / sun[1]));
            const clip = clipOf(fit, point);
            try testing.expect(clip[2] >= 0 and clip[2] <= 1);
        }
    };
    // As deep as the ground's thickness along the rays at least, and short of
    // the 700 m the scene sphere would give.
    const thickness = world.max[1] - world.min[1];
    try testing.expect(fit.depth_span >= thickness / sun[1]);
    try testing.expect(fit.depth_span < (thickness + 24) / sun[1]);
    try testing.expectApproxEqRel(@as(f32, 24), fit.lateral_span, 0.01);
    try testing.expectApproxEqRel(fit.lateral_span / 4096, fit.texel_world_size, 1e-6);
}

test "a camera moving less than a texel keeps the cascade bitwise" {
    const a = try SunShadowFit.computeCascade(world, sun, 4096, 24, .{ 40, 2, 15 });
    const b = try SunShadowFit.computeCascade(world, sun, 4096, 24, .{ 40.0005, 2, 15.0005 });
    try testing.expect(sameMatrix(a.view_proj, b.view_proj));
}

test "a moved centre moves the map by whole texels" {
    const a = try SunShadowFit.computeCascade(world, sun, 4096, 24, .{ 40, 2, 15 });
    const b = try SunShadowFit.computeCascade(world, sun, 4096, 24, .{ 47.3, 2, 9.1 });
    const point: res.Vec3 = .{ 43, 0, 12 };
    const pa = clipOf(a, point);
    const pb = clipOf(b, point);
    const texels_x = (pb[0] - pa[0]) * 4096 / 2;
    const texels_y = (pb[1] - pa[1]) * 4096 / 2;
    try testing.expect(@abs(texels_x) + @abs(texels_y) > 100);
    try testing.expectApproxEqAbs(@round(texels_x), texels_x, 0.02);
    try testing.expectApproxEqAbs(@round(texels_y), texels_y, 0.02);
}

test "parallax and staleness hold for a cascade as for the single fit" {
    const fit = try SunShadowFit.computeCascade(world, sun, 4096, 24, .{ 40, 2, 15 });
    try testing.expect(!fit.stale(sun));
    const zero = fit.parallax(sun);
    try testing.expectApproxEqAbs(@as(f32, 0), zero[0], 1e-5);
    try testing.expectApproxEqAbs(@as(f32, 0), zero[1], 1e-5);
    // A point and a caster above it toward the turned sun land on one texel
    // once the shift is applied, as tests/sun_shadow.zig checks the single fit.
    const turned = unit(.{ 0.41, 0.7, -0.3 });
    const shift = fit.parallax(turned);
    const receiver: res.Vec3 = .{ 41, 0, 14 };
    const caster = receiver + turned * @as(res.Vec3, @splat(3));
    const r = clipOf(fit, receiver);
    const c = clipOf(fit, caster);
    const depth = r[2] - c[2];
    const expected_x = (r[0] * 0.5 + 0.5) + shift[0] * depth;
    const expected_y = (r[1] * 0.5 + 0.5) + shift[1] * depth;
    try testing.expectApproxEqAbs(c[0] * 0.5 + 0.5, expected_x, 1e-4);
    try testing.expectApproxEqAbs(c[1] * 0.5 + 0.5, expected_y, 1e-4);
}

test "degenerate cascade input is an error" {
    try testing.expectError(error.DegenerateBounds, SunShadowFit.computeCascade(world, sun, 4096, 0, .{ 0, 0, 0 }));
    try testing.expectError(error.DegenerateBounds, SunShadowFit.computeCascade(world, sun, 4096, 24, .{ std.math.nan(f32), 0, 0 }));
    try testing.expectError(error.DegenerateSunDirection, SunShadowFit.computeCascade(world, .{ 0, 0, 0 }, 4096, 24, .{ 0, 0, 0 }));
    const inverted: Aabb = .{ .min = world.max, .max = world.min };
    try testing.expectError(error.DegenerateBounds, SunShadowFit.computeCascade(inverted, sun, 4096, 24, .{ 0, 0, 0 }));
}

test "a small scene keeps one map around its sphere" {
    var cascades: SunCascades = .{};
    const room: Aabb = .{ .min = .{ -5, -4, -5 }, .max = .{ 5, 6, 5 } };
    try cascades.refit(room, sun, .{ 0, 1, 0 }, settings);
    try testing.expectEqual(@as(u32, 1), cascades.count);
    const only = cascades.cascades[0];
    try testing.expectEqual(scene.SunCascadeImage.fine, only.image);
    const single = try SunShadowFit.compute(scene.sphereAroundAabb(room), sun, 4096);
    try testing.expect(sameMatrix(single.view_proj, only.target.?.view_proj));
}

test "a scene between the two widths has a near cascade and the scene map" {
    var cascades: SunCascades = .{};
    try cascades.refit(.{ .min = .{ -20, -20, -20 }, .max = .{ 20, 20, 20 } }, sun, .{ 0, 0, 0 }, settings);
    try testing.expectEqual(@as(u32, 2), cascades.count);
    try testing.expectEqual(scene.SunCascadeImage.coarse, cascades.cascades[1].image);
    try testing.expectEqual(@as(f32, 0), cascades.cascades[1].width);
}

test "a capped count keeps the last kept cascade's square, and lifting it restores the scene map" {
    var capped = settings;
    capped.count = 1;
    var cascades: SunCascades = .{};
    try cascades.refit(world, sun, .{ 0, 0, 0 }, capped);
    try testing.expectEqual(@as(u32, 1), cascades.count);
    try testing.expectEqual(settings.widths[0], cascades.cascades[0].width);
    const square = try SunShadowFit.computeCascade(world, sun, 4096, settings.widths[0], .{ 0, 0, 0 });
    try testing.expect(sameMatrix(square.view_proj, cascades.cascades[0].target.?.view_proj));

    // The world is wider than the second width and narrower than the third:
    // three cascades uncapped, so two keeps the second's square.
    capped.count = 2;
    try cascades.refit(world, sun, .{ 0, 0, 0 }, capped);
    try testing.expectEqual(@as(u32, 2), cascades.count);
    try testing.expectEqual(settings.widths[1], cascades.cascades[1].width);

    try cascades.refit(world, sun, .{ 0, 0, 0 }, settings);
    try testing.expectEqual(@as(u32, 3), cascades.count);
    try testing.expectEqual(@as(f32, 0), cascades.cascades[2].width);
}

fn bakeAll(cascades: *SunCascades) !void {
    var frames: u32 = 0;
    while (cascades.next()) |index| : (frames += 1) {
        cascades.baked(index);
        try testing.expect(frames < 8);
    }
}

test "one cascade bakes per frame, the finer first, and a passed one is served next" {
    var cascades: SunCascades = .{};
    try cascades.refit(world, sun, .{ 0, 0, 0 }, settings);
    try testing.expectEqual(@as(u32, 3), cascades.count);
    try testing.expectEqual(@as(?u32, 0), cascades.next());
    cascades.baked(0);
    try testing.expectEqual(@as(?u32, 1), cascades.next());
    cascades.baked(1);
    // The near cascade asks again before the far one has had its turn: the
    // far one has waited two frames, so it goes first.
    cascades.invalidate();
    cascades.cascades[2].waiting = 2;
    try testing.expectEqual(@as(?u32, 2), cascades.next());
}

test "casters that move every frame still bake every cascade in turn" {
    var cascades: SunCascades = .{};
    try cascades.refit(world, sun, .{ 0, 0, 0 }, settings);
    try bakeAll(&cascades);
    var seen = [_]u32{ 0, 0, 0 };
    for (0..9) |_| {
        cascades.invalidate();
        const index = cascades.next().?;
        seen[index] += 1;
        cascades.baked(index);
    }
    for (seen) |count| try testing.expect(count >= 2);
}

test "walking moves the near square after a quarter of its width and the far map never" {
    var cascades: SunCascades = .{};
    try cascades.refit(world, sun, .{ 0, 0, 0 }, settings);
    try bakeAll(&cascades);
    try cascades.refit(world, sun, .{ 0, 0, 4 }, settings);
    try testing.expect(cascades.next() == null);
    try cascades.refit(world, sun, .{ 0, 0, 14 }, settings);
    try testing.expect(cascades.cascades[0].target != null);
    try testing.expect(cascades.cascades[1].target == null);
    try testing.expect(cascades.cascades[2].target == null);
    try bakeAll(&cascades);
    try cascades.refit(world, sun, .{ 0, 0, 300 }, settings);
    try testing.expect(cascades.cascades[1].target != null);
    try testing.expect(cascades.cascades[2].target == null);
}

test "a moved square fades from the old one; changed casters fade from nothing" {
    var cascades: SunCascades = .{};
    try cascades.refit(world, sun, .{ 0, 0, 0 }, settings);
    try bakeAll(&cascades);
    try testing.expect(cascades.cascades[0].previous == null);
    const first_layer = cascades.cascades[0].shownLayer();

    try cascades.refit(world, sun, .{ 0, 0, 14 }, settings);
    try testing.expectEqual(1 - first_layer, cascades.cascades[0].bakeLayer());
    try bakeAll(&cascades);
    try testing.expect(cascades.cascades[0].previous != null);
    try testing.expectEqual(1 - first_layer, cascades.cascades[0].shownLayer());
    try testing.expectEqual(first_layer, cascades.cascades[0].previousLayer());
    try testing.expectEqual(@as(f32, 0), cascades.cascades[0].share());
    cascades.advance(0.5);
    try testing.expectApproxEqAbs(@as(f32, 0.5), cascades.cascades[0].share(), 1e-6);
    cascades.advance(0.6);
    try testing.expect(cascades.cascades[0].previous == null);

    cascades.invalidate();
    try bakeAll(&cascades);
    for (cascades.active()) |cascade| try testing.expect(cascade.previous == null);
}

test "a turned sun re-aims every cascade" {
    var cascades: SunCascades = .{};
    try cascades.refit(world, sun, .{ 0, 0, 0 }, settings);
    try bakeAll(&cascades);
    try cascades.refit(world, unit(.{ 0.4, 0.7005, -0.3 }), .{ 0, 0, 0 }, settings);
    try testing.expect(cascades.next() == null);
    try cascades.refit(world, unit(.{ 0.45, 0.7, -0.3 }), .{ 0, 0, 0 }, settings);
    for (cascades.active()) |cascade| try testing.expect(cascade.target != null);
}

test "the coarse cascades take two layers each of the small image" {
    var cascades: SunCascades = .{};
    try cascades.refit(world, sun, .{ 0, 0, 0 }, settings);
    try testing.expectEqual(@as(u32, 0), cascades.cascades[0].base_layer);
    try testing.expectEqual(@as(u32, 0), cascades.cascades[1].base_layer);
    try testing.expectEqual(@as(u32, 2), cascades.cascades[2].base_layer);
    try testing.expectEqual(@as(u32, 2048), @as(u32, @intFromFloat(cascades.cascades[1].target.?.lateral_span / cascades.cascades[1].target.?.texel_world_size + 0.5)));
}

test "another scene box keeps the shown maps and bakes only the fits it changes" {
    var cascades: SunCascades = .{};
    try cascades.refit(world, sun, .{ 0, 0, 0 }, settings);
    try bakeAll(&cascades);

    // Wider across: the near columns are as they were, the sphere is not.
    var wider = world;
    wider.max[0] += 10;
    try cascades.refit(wider, sun, .{ 0, 0, 0 }, settings);
    for (cascades.active()) |cascade| try testing.expect(cascade.shown != null);
    try testing.expect(cascades.cascades[0].target == null);
    try testing.expect(cascades.cascades[2].target != null);
    try bakeAll(&cascades);

    // Taller: every column is deeper, so every cascade is fitted again, and
    // still nothing shown is dropped.
    var taller = wider;
    taller.max[1] += 30;
    try cascades.refit(taller, sun, .{ 0, 0, 0 }, settings);
    for (cascades.active()) |cascade| {
        try testing.expect(cascade.shown != null);
        try testing.expect(cascade.target != null);
    }
}

test "a cascade's square holds the slice of the view it is fitted to, not the ground under the eye's shadow" {
    var cascades: SunCascades = .{};
    // 30 m up, looking 30 degrees down, a 70 degree by 16:10 image.
    const forward = unit(.{ 0, -0.5, 0.866 });
    const right: res.Vec3 = .{ -1, 0, 0 };
    const up = unit(zm.vecToArr3(zm.cross3(zm.f32x4(right[0], right[1], right[2], 0), zm.f32x4(forward[0], forward[1], forward[2], 0))));
    const tan_y = @tan(std.math.degreesToRadians(35.0));
    const tan_x = tan_y * 1.6;
    const view: scene.SunCascadeView = .{ .eye = .{ 0, 30, 0 }, .forward = forward, .spread = @sqrt(tan_x * tan_x + tan_y * tan_y) };
    try cascades.refitView(world, sun, view, settings);
    const near = cascades.cascades[0].target.?;
    // The slice the near square is for: from the eye to the depth whose
    // sphere is 24 m across.
    const depth = 12 / @max(view.spread, 1);
    for ([_]f32{ -1, 1 }) |sx| for ([_]f32{ -1, 1 }) |sy| {
        const corner = view.eye + forward * @as(res.Vec3, @splat(depth)) +
            right * @as(res.Vec3, @splat(sx * tan_x * depth)) + up * @as(res.Vec3, @splat(sy * tan_y * depth));
        const clip = clipOf(near, corner);
        try testing.expect(@abs(clip[0]) <= 1 and @abs(clip[1]) <= 1);
    };
    const eye = clipOf(near, view.eye);
    try testing.expect(@abs(eye[0]) <= 1 and @abs(eye[1]) <= 1);
}

// Ground two kilometres across: wider than every square, so all four
// cascades fit.
const wide: Aabb = .{ .min = .{ -1000, -40, -1000 }, .max = .{ 1000, 60, 1000 } };

test "a scene wider than every square has four cascades, the coarse ones two layers each of the small image" {
    var cascades: SunCascades = .{};
    try cascades.refit(wide, sun, .{ 0, 0, 0 }, settings);
    try testing.expectEqual(@as(u32, 4), cascades.count);
    try testing.expectEqual(scene.SunCascadeImage.fine, cascades.cascades[0].image);
    for (cascades.cascades[1..4], [_]u32{ 0, 2, 4 }) |cascade, layer| {
        try testing.expectEqual(scene.SunCascadeImage.coarse, cascade.image);
        try testing.expectEqual(layer, cascade.base_layer);
    }
    try testing.expectEqual(@as(f32, 1024), cascades.cascades[2].width);
    try testing.expectEqual(@as(f32, 0), cascades.cascades[3].width);

    // The test ground is narrower than the third square: three cascades.
    try cascades.refit(world, sun, .{ 0, 0, 0 }, settings);
    try testing.expectEqual(@as(u32, 3), cascades.count);
}

test "a recast waits each cascade's own interval" {
    var cascades: SunCascades = .{};
    try cascades.refit(wide, sun, .{ 0, 0, 0 }, settings);
    try bakeAll(&cascades);
    cascades.recast(.{ .min = .{ -2, -1, -2 }, .max = .{ 2, 1, 2 } });
    cascades.advance(0.3);
    try testing.expect(cascades.cascades[0].target != null);
    try testing.expectEqual(scene.SunCascadeBakeReason.recast, cascades.cascades[0].reason);
    for (cascades.cascades[1..4]) |cascade| try testing.expect(cascade.target == null);
    cascades.advance(0.8);
    try testing.expect(cascades.cascades[1].target != null);
    try testing.expect(cascades.cascades[2].target == null);
    cascades.advance(3);
    try testing.expect(cascades.cascades[2].target != null);
    try testing.expect(cascades.cascades[3].target == null);
    cascades.advance(4);
    try testing.expect(cascades.cascades[3].target != null);
}

test "each wait says what caused it, a turn before a walk" {
    var cascades: SunCascades = .{};
    try cascades.refit(world, sun, .{ 0, 0, 0 }, settings);
    for (cascades.active()) |cascade| try testing.expectEqual(scene.SunCascadeBakeReason.first, cascade.reason);
    try bakeAll(&cascades);

    try cascades.refit(world, sun, .{ 0, 0, 14 }, settings);
    try testing.expectEqual(scene.SunCascadeBakeReason.walked, cascades.cascades[0].reason);
    try bakeAll(&cascades);

    try cascades.refit(world, unit(.{ 0.45, 0.7, -0.3 }), .{ 0, 0, 28 }, settings);
    try testing.expectEqual(scene.SunCascadeBakeReason.turned, cascades.cascades[0].reason);
    try bakeAll(&cascades);

    var wider = world;
    wider.max[0] += 10;
    try cascades.refit(wider, unit(.{ 0.45, 0.7, -0.3 }), .{ 0, 0, 28 }, settings);
    try testing.expectEqual(scene.SunCascadeBakeReason.reboxed, cascades.cascades[2].reason);
    try bakeAll(&cascades);

    cascades.invalidate();
    for (cascades.active()) |cascade| try testing.expectEqual(scene.SunCascadeBakeReason.invalidated, cascade.reason);
}
