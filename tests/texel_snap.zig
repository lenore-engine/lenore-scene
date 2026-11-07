const std = @import("std");
const zm = @import("zmath");
const res = @import("lenore-resources");
const scene = @import("lenore-scene");

const testing = std.testing;
const Camera = scene.Camera;

const tolerance = 1e-4;

// 320 x 180 texels over a view 9 units high: a texel is 0.05 units.
const texels_high = 180;
const texels_wide = 320;
const aspect = 320.0 / 180.0;
const texel = 9.0 / 180.0;

fn topDown(eye: res.Vec3) Camera {
    return .{
        .anchor = .{ .eye = eye },
        .yaw = -1.2,
        .pitch = -0.52,
        .projection = .{ .orthographic = .{ .height = 9, .near = -20, .far = 60 } },
    };
}

fn dot(a: res.Vec3, b: res.Vec3) f32 {
    return @reduce(.Add, a * b);
}

// Where a world point lands on the target, in texels from its left and top.
fn texelOf(camera: Camera, point: res.Vec3) ![2]f32 {
    const clip = zm.mul(zm.f32x4(point[0], point[1], point[2], 1), try camera.viewProjection(aspect));
    return .{
        (clip[0] / clip[3] * 0.5 + 0.5) * texels_wide,
        (0.5 - clip[1] / clip[3] * 0.5) * texels_high,
    };
}

test "the snapped eye sits on whole texels across the view plane" {
    const snapped = try scene.snapToTexels(topDown(.{ 3.217, 1.04, -7.731 }), texels_high);
    const place = snapped.camera.placement();
    for ([_]res.Vec3{ place.right, place.up }) |axis| {
        const index = dot(place.position, axis) / texel;
        try testing.expectApproxEqAbs(@round(index), index, tolerance);
    }
}

test "the grid place is the snapped eye's whole texels along right and up" {
    const snapped = try scene.snapToTexels(topDown(.{ 3.217, 1.04, -7.731 }), texels_high);
    const place = snapped.camera.placement();
    try testing.expectApproxEqAbs(dot(place.position, place.right) / texel, snapped.texel[0], tolerance);
    try testing.expectApproxEqAbs(dot(place.position, place.up) / texel, snapped.texel[1], tolerance);
    for (snapped.texel) |lane| try testing.expectEqual(@round(lane), lane);
}

test "the remainder carries the snapped eye back to the authored one" {
    const authored = topDown(.{ 3.217, 1.04, -7.731 });
    const snapped = try scene.snapToTexels(authored, texels_high);
    const place = snapped.camera.placement();
    const restored = place.position +
        place.right * @as(res.Vec3, @splat(snapped.remainder[0] * texel)) +
        place.up * @as(res.Vec3, @splat(snapped.remainder[1] * texel));

    const eye = authored.placement().position;
    inline for (0..3) |axis| try testing.expectApproxEqAbs(eye[axis], restored[axis], tolerance);
    for (snapped.remainder) |lane| try testing.expect(@abs(lane) <= 0.5 + tolerance);
}

test "a still point keeps its place within a texel while the camera pans" {
    // The whole contract, stated against the matrix the geometry path uses: the
    // fraction of a texel a point lands on does not change, so its edge does not
    // crawl from one texel to the next.
    const point: res.Vec3 = .{ 0.73, 0.2, -1.9 };
    const first = try texelOf((try scene.snapToTexels(topDown(.{ 0, 0, 0 }), texels_high)).camera, point);
    var eye: res.Vec3 = .{ 0, 0, 0 };
    for (0..40) |_| {
        eye += res.Vec3{ 0.0137, 0.0021, -0.0093 };
        const here = try texelOf((try scene.snapToTexels(topDown(eye), texels_high)).camera, point);
        inline for (0..2) |lane| {
            const drift = (here[lane] - first[lane]) - @round(here[lane] - first[lane]);
            try testing.expectApproxEqAbs(0.0, drift, tolerance);
        }
    }
}

test "moving along the view direction changes nothing" {
    const start: res.Vec3 = .{ 1.31, 0.4, 2.77 };
    const front = topDown(start).placement().front;
    const near = try scene.snapToTexels(topDown(start), texels_high);
    const far = try scene.snapToTexels(topDown(start + front * @as(res.Vec3, @splat(13))), texels_high);
    inline for (0..2) |lane| try testing.expectApproxEqAbs(near.remainder[lane], far.remainder[lane], tolerance);
}

test "an orbiting camera keeps its anchor and lands on the same eye" {
    const eye = topDown(.{ 2.5, 6, 4.1 });
    var orbiting = eye;
    orbiting.orbitAround(.{ 2.6, 0, 1.3 });
    // Orbiting moved the angles; aim the eye anchor the same way to compare.
    var aimed = eye;
    aimed.yaw = orbiting.yaw;
    aimed.pitch = orbiting.pitch;

    const from_eye = try scene.snapToTexels(aimed, texels_high);
    const from_orbit = try scene.snapToTexels(orbiting, texels_high);
    try testing.expect(from_orbit.camera.anchor == .orbit);
    const a = from_eye.camera.placement().position;
    const b = from_orbit.camera.placement().position;
    inline for (0..3) |axis| try testing.expectApproxEqAbs(a[axis], b[axis], tolerance);
}

test "a camera with no texel size is refused" {
    try testing.expectError(error.NotOrthographic, scene.snapToTexels(.{}, texels_high));
    try testing.expectError(error.EmptyTarget, scene.snapToTexels(topDown(.{ 0, 0, 0 }), 0));

    for ([_]f32{ 0, -1, std.math.nan(f32), std.math.inf(f32) }) |height| {
        var camera = topDown(.{ 0, 0, 0 });
        camera.projection.orthographic.height = height;
        try testing.expectError(error.DegenerateProjection, scene.snapToTexels(camera, texels_high));
    }
}
