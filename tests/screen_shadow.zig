const std = @import("std");
const zm = @import("zmath");
const scene = @import("lenore-scene");
const sss = scene.screen_shadow;
const testing = std.testing;

// Output of Sony's unmodified bend_sss_cpu.h, compiled with zig c++.
const Case = struct { light: [4]f32, coordinate: [4]f32, dispatches: []const sss.Dispatch };
const cases = [_]Case{
    .{ .light = .{ -8, 0, 0.300000012, 1 }, .coordinate = .{ -4480, 360, 0.300000012, 1 }, .dispatches = &.{
        .{ .wave_count = .{ 64, 22, 7 }, .wave_offset = .{ 4416, 64 } },
        .{ .wave_count = .{ 64, 21, 7 }, .wave_offset = .{ 4480, -384 } },
    } },
    .{ .light = .{ 8, 0, 0.300000012, 1 }, .coordinate = .{ 5760, 360, 0.300000012, 1 }, .dispatches = &.{
        .{ .wave_count = .{ 64, 20, 7 }, .wave_offset = .{ -5760, 0 } },
        .{ .wave_count = .{ 64, 21, 7 }, .wave_offset = .{ -5760, -448 } },
    } },
    .{ .light = .{ 0, 8, 0.300000012, 1 }, .coordinate = .{ 640, -2520, 0.300000012, 1 }, .dispatches = &.{
        .{ .wave_count = .{ 64, 11, 13 }, .wave_offset = .{ -704, 2496 } },
        .{ .wave_count = .{ 64, 11, 12 }, .wave_offset = .{ 0, 2560 } },
    } },
    .{ .light = .{ 0, -8, 0.300000012, 1 }, .coordinate = .{ 640, 3240, 0.300000012, 1 }, .dispatches = &.{
        .{ .wave_count = .{ 64, 11, 12 }, .wave_offset = .{ -640, -3264 } },
        .{ .wave_count = .{ 64, 11, 13 }, .wave_offset = .{ 64, -3264 } },
    } },
    .{ .light = .{ 0.0299999993, -0.0399999991, 0.300000012, 1 }, .coordinate = .{ 659.199951, 374.399994, 0.300000012, 1 }, .dispatches = &.{
        .{ .wave_count = .{ 64, 11, 7 }, .wave_offset = .{ -704, 0 } },
        .{ .wave_count = .{ 64, 6, 6 }, .wave_offset = .{ 0, 64 } },
        .{ .wave_count = .{ 64, 5, 7 }, .wave_offset = .{ 384, 64 } },
        .{ .wave_count = .{ 64, 7, 6 }, .wave_offset = .{ -384, -384 } },
        .{ .wave_count = .{ 64, 5, 7 }, .wave_offset = .{ -704, -448 } },
        .{ .wave_count = .{ 64, 10, 7 }, .wave_offset = .{ 64, -384 } },
    } },
    .{ .light = .{ -0.920000017, 0.879999995, 0.300000012, 1 }, .coordinate = .{ 51.1999893, 43.2000008, 0.300000012, 1 }, .dispatches = &.{
        .{ .wave_count = .{ 64, 1, 2 }, .wave_offset = .{ -64, 0 } },
        .{ .wave_count = .{ 64, 2, 10 }, .wave_offset = .{ -128, 128 } },
        .{ .wave_count = .{ 64, 12, 11 }, .wave_offset = .{ 0, 64 } },
        .{ .wave_count = .{ 64, 9, 12 }, .wave_offset = .{ 768, 64 } },
        .{ .wave_count = .{ 64, 1, 1 }, .wave_offset = .{ 0, -64 } },
        .{ .wave_count = .{ 64, 1, 2 }, .wave_offset = .{ -64, -128 } },
        .{ .wave_count = .{ 64, 20, 2 }, .wave_offset = .{ 64, -64 } },
    } },
    .{ .light = .{ 0.400000006, -0.200000003, 0.300000012, -1 }, .coordinate = .{ 384, 288, -0.300000012, -1 }, .dispatches = &.{
        .{ .wave_count = .{ 64, 6, 7 }, .wave_offset = .{ -384, 0 } },
        .{ .wave_count = .{ 64, 7, 1 }, .wave_offset = .{ -448, 448 } },
        .{ .wave_count = .{ 64, 7, 7 }, .wave_offset = .{ 0, 64 } },
        .{ .wave_count = .{ 64, 8, 8 }, .wave_offset = .{ 448, 64 } },
        .{ .wave_count = .{ 64, 5, 5 }, .wave_offset = .{ -256, -320 } },
        .{ .wave_count = .{ 64, 2, 6 }, .wave_offset = .{ -384, -384 } },
        .{ .wave_count = .{ 64, 14, 6 }, .wave_offset = .{ 64, -320 } },
    } },
    .{ .light = .{ 0.00999999978, -0.0199999996, 0.300000012, 9.99999997e-07 }, .coordinate = .{ 50640, 56610, 300000, 1 }, .dispatches = &.{
        .{ .wave_count = .{ 64, 22, 12 }, .wave_offset = .{ -50688, -56640 } },
    } },
    .{ .light = .{ 0.00999999978, 0.0199999996, 0.300000012, 0 }, .coordinate = .{ 50640, -55890, 0, -1 }, .dispatches = &.{
        .{ .wave_count = .{ 64, 22, 13 }, .wave_offset = .{ -50752, 55872 } },
    } },
    .{ .light = .{ 0.00999999978, -0.0199999996, 0.300000012, -9.99999997e-07 }, .coordinate = .{ -49360, -55890, -300000, -1 }, .dispatches = &.{
        .{ .wave_count = .{ 64, 22, 12 }, .wave_offset = .{ 49344, 55936 } },
    } },
};

test "dispatches match Bend's C++ oracle" {
    for (cases) |c| {
        const result = sss.buildDispatchList(c.light, .{ 1280, 720 }, .{ 0, 0 }, .{ 1280, 720 });
        try testing.expectEqual(c.dispatches.len, result.count);
        try testing.expectEqualSlices(sss.Dispatch, c.dispatches, result.dispatches[0..result.count]);
        for (c.coordinate, result.light_coordinate) |want, got| {
            if (want == 0) try testing.expectEqual(want, got) else try testing.expectApproxEqRel(want, got, 1e-6);
        }
    }
}

test "camera clip coordinates land at the depth pixel after the Vulkan Y flip and jitter" {
    const camera: scene.Camera = .{ .projection = .{ .perspective = .{ .near = 0.05, .far = 25000 } } };
    const view_proj = try camera.viewProjection(1280.0 / 720.0);
    const point = zm.f32x4(1.3, 0.7, -5, 1);
    const up = zm.mul(point, view_proj);
    // The device camera flips clip Y and then adds jitter times clip W.
    const jitter = [2]f32{ 0.0003, -0.0007 };
    const device = [4]f32{ up[0] + jitter[0] * up[3], -up[1] + jitter[1] * up[3], up[2], up[3] };
    const light = [4]f32{ device[0], -device[1], device[2], device[3] };
    const result = sss.buildDispatchList(light, .{ 1280, 720 }, .{ 0, 0 }, .{ 1280, 720 });
    // scene.slang reconstructs device coordinates as 2 * pixel / extent - 1.
    for (0..2) |axis| {
        const extent: f32 = if (axis == 0) 1280 else 720;
        const ndc = 2 * result.light_coordinate[axis] / extent - 1;
        try testing.expectApproxEqAbs(device[axis] / device[3], ndc, 1e-6);
    }
    try testing.expectApproxEqRel(device[2] / device[3], result.light_coordinate[2], 1e-6);
}
