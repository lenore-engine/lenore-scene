// Local fog: boxes of participating medium a level places, each with its own
// density, soft border, fall-off with height and drifting noise. The frame's
// fog pass marches only through them, so a room without one costs nothing.
//
// A box is turned about the vertical only, which is all a level's fog needs
// and keeps the shader's way into its local frame to one 2D rotation.

const std = @import("std");
const resources = @import("lenore-resources");

const Vec3 = resources.Vec3;

pub const capacity = 16;

// Six RGBA32F texels a volume, `capacity` volumes in a row:
//   0  centre xyz, yaw
//   1  half extents xyz, density
//   2  flow xyz, spread
//   3  edge, falloff, noise, noise scale
//   4  taper, back, source xz
//   5  radius, yzw zero
pub const texels_per_volume = 6;
pub const Texels = [capacity * texels_per_volume][4]f32;

pub const Volume = struct {
    centre: Vec3,
    // Half the box along its own axes, in metres.
    half: Vec3,
    // The turn about +Y, in radians, right-handed: a positive yaw takes the
    // box's +X toward the world's -Z.
    yaw: f32 = 0,
    // Extinction per metre where the box is whole.
    density: f32,
    // The soft border, as a share of each half extent: zero is a hard box,
    // one fades from the centre.
    edge: f32 = 0.25,
    // Metres over which density halves going up from the box's floor; zero
    // keeps it level.
    falloff: f32 = 0,
    // Metres a second the noise drifts, in the world's axes.
    flow: Vec3 = .{ 0, 0, 0 },
    // Metres a second the noise moves outward from `source`, across the
    // floor: fog spreading from where it lands.
    spread: f32 = 0,
    // Where the fog lands, in the world's x and z: what `spread` moves away
    // from and `radius` thins away from. Null is the box's centre.
    source: ?[2]f32 = null,
    // Metres over which density halves going away from `source` across the
    // floor; zero keeps it even. With a box larger than the fog, this and
    // the noise give the fog its outline rather than the box.
    radius: f32 = 0,
    // How much the noise takes away, zero leaving the density even.
    noise: f32 = 0,
    // The noise's feature size in metres.
    noise_scale: f32 = 1,
    // What the horizontal half extents are at the top of the box, as a share
    // of those at its floor: one is a box, below one a fan widening downward,
    // fog pouring from a narrow opening.
    taper: f32 = 1,
    // Metres over which density halves going away from the box's own -Z
    // face; zero keeps it even. Fog that clings to the wall it falls down.
    back: f32 = 0,
};

pub const Error = error{ TooManyVolumes, InvalidVolume };

pub fn pack(volumes: []const Volume, out: *Texels) Error!void {
    if (volumes.len > capacity) return error.TooManyVolumes;
    out.* = @splat(@splat(0));
    for (volumes, 0..) |volume, index| {
        try check(volume);
        const at = index * texels_per_volume;
        out[at + 0] = .{ volume.centre[0], volume.centre[1], volume.centre[2], volume.yaw };
        out[at + 1] = .{ volume.half[0], volume.half[1], volume.half[2], volume.density };
        out[at + 2] = .{ volume.flow[0], volume.flow[1], volume.flow[2], volume.spread };
        out[at + 3] = .{ volume.edge, volume.falloff, volume.noise, volume.noise_scale };
        const source = volume.source orelse .{ volume.centre[0], volume.centre[2] };
        out[at + 4] = .{ volume.taper, volume.back, source[0], source[1] };
        out[at + 5] = .{ volume.radius, 0, 0, 0 };
    }
}

// Data from a level file, so every bound is checked rather than asserted.
fn check(volume: Volume) Error!void {
    inline for (0..3) |axis| {
        if (!std.math.isFinite(volume.centre[axis]) or !std.math.isFinite(volume.flow[axis])) return error.InvalidVolume;
        if (!(volume.half[axis] > 0 and volume.half[axis] < std.math.inf(f32))) return error.InvalidVolume;
    }
    if (!std.math.isFinite(volume.yaw) or !std.math.isFinite(volume.spread)) return error.InvalidVolume;
    if (!(volume.density >= 0 and volume.density < std.math.inf(f32))) return error.InvalidVolume;
    if (!(volume.edge >= 0 and volume.edge <= 1)) return error.InvalidVolume;
    if (!(volume.falloff >= 0 and volume.falloff < std.math.inf(f32))) return error.InvalidVolume;
    if (!(volume.noise >= 0 and volume.noise <= 1)) return error.InvalidVolume;
    if (!(volume.noise_scale > 0 and volume.noise_scale < std.math.inf(f32))) return error.InvalidVolume;
    if (!(volume.taper > 0 and volume.taper <= 1)) return error.InvalidVolume;
    if (!(volume.back >= 0 and volume.back < std.math.inf(f32))) return error.InvalidVolume;
    if (!(volume.radius >= 0 and volume.radius < std.math.inf(f32))) return error.InvalidVolume;
    if (volume.source) |source| {
        if (!std.math.isFinite(source[0]) or !std.math.isFinite(source[1])) return error.InvalidVolume;
    }
}
