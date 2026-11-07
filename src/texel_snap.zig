// An orthographic camera held on its own texel grid, so a picture rendered at a
// low resolution and enlarged by whole pixels does not crawl as the camera pans.
//
// The eye moves across the view plane only in whole texels of the target. A
// texel then covers the same piece of the world from one frame to the next, and
// a still edge stays on the same texel. What the snap takes off the eye comes
// back as a remainder in texels, for the pass that enlarges the picture to
// shift it by, so the pan on screen stays as smooth as the output's pixels.
//
// Movement along the view direction is left alone: under a parallel projection
// it changes nothing on the target but depth.

const std = @import("std");
const resources = @import("lenore-resources");

const camera_file = @import("camera.zig");
const Camera = camera_file.Camera;

const Vec3 = resources.Vec3;

pub const Error = error{
    // A perspective camera has no texel size: a texel covers more of the world
    // the further away it looks.
    NotOrthographic,

    // The view height cannot be divided into texels.
    DegenerateProjection,

    // A target with no rows.
    EmptyTarget,
};

pub const Snapped = struct {
    // The camera to draw with: the authored one with its eye on the grid, the
    // anchor kept in the form it was given.
    camera: Camera,

    // Where the authored eye lies from the snapped one, in texels along the
    // view's right and up. Each lane is within half a texel of zero.
    remainder: [2]f32,

    // The snapped eye's place on the grid, in whole texels along right and
    // up from the world origin. A pattern laid over the target and offset by
    // this stays on the world as the camera pans, rather than on the screen.
    // Whole numbers while they stay below 2^24.
    texel: [2]f32,
};

// `texels_high` is the height of the target the camera draws into, the rows
// the projection's `height` spans.
//
// The grid is anchored at the world origin, so the remainder keeps the bits of
// an f32's 24-bit mantissa that the texel index does not use: 4096 texels out,
// it is good to 2^-11 of a texel.
pub fn snap(camera: Camera, texels_high: u32) Error!Snapped {
    const orthographic = switch (camera.projection) {
        .orthographic => |orthographic| orthographic,
        .perspective => return error.NotOrthographic,
    };
    if (!(orthographic.height > 0) or !std.math.isFinite(orthographic.height)) return error.DegenerateProjection;
    if (texels_high == 0) return error.EmptyTarget;

    const texel = orthographic.height / @as(f32, @floatFromInt(texels_high));
    const place = camera.placement();
    const across = @reduce(.Add, place.position * place.right) / texel;
    const upward = @reduce(.Add, place.position * place.up) / texel;
    const shift_across = @round(across) - across;
    const shift_up = @round(upward) - upward;
    const shift = place.right * @as(Vec3, @splat(shift_across * texel)) +
        place.up * @as(Vec3, @splat(shift_up * texel));

    var snapped = camera;
    snapped.anchor = switch (camera.anchor) {
        .eye => |eye| .{ .eye = eye + shift },
        .orbit => |orbit| .{ .orbit = .{ .target = orbit.target + shift, .distance = orbit.distance } },
    };
    return .{
        .camera = snapped,
        .remainder = .{ -shift_across, -shift_up },
        .texel = .{ @round(across), @round(upward) },
    };
}
