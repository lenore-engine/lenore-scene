// The air's glow round the moon, baked once instead of summed per pixel.
//
// The stage-6 background sums two lobes over 17 points spread over the
// visible face, each weighted by its Lommel-Seeliger brightness, so a
// crescent glows round the crescent only (`sky.slang`, as Reclaim tuned it
// with Kira). That sum depends on the angle from the moon's centre, the
// azimuth about it from the sunward side, the phase angle and the drawn
// radius, and on nothing in the frame. The table holds it over the first
// three for one radius, per unit of the disc's mean luminance.
const std = @import("std");
const V = @Vector(3, f64);

// x: the square root of the angle from the centre over `reach_degrees`, so
// the texels crowd where the near lobe falls. y: the azimuth from the
// sunward side, zero to pi, the glow being mirror symmetric about the plane
// through the sun. z: the phase angle, from new (sun behind the moon) to full.
pub const angles = 128;
pub const azimuths = 32;
pub const phases = 32;
// Past this the far lobe is under 3e-6 of the disc and the edge texels are
// that small, so a clamped lookup fades to nothing without a seam.
pub const reach_degrees = 90.0;

const near = 0.5;
const near_degrees = 0.4;
const far = 0.02;
const far_degrees = 10.0;

// `out` holds angles * azimuths * phases texels, x fastest.
pub fn bake(out: [][4]f16, sin_radius: f32) error{ InvalidRadius, WrongLength }!void {
    if (!(sin_radius > 0 and sin_radius < 0.5)) return error.InvalidRadius;
    if (out.len != angles * azimuths * phases) return error.WrongLength;
    const r: f64 = sin_radius;
    const c: V = .{ 0, 0, 1 };
    const up: V = .{ 0, 1, 0 };
    const east: V = .{ 1, 0, 0 };
    for (0..phases) |iz| {
        const phase = std.math.pi * @as(f64, @floatFromInt(iz)) / (phases - 1);
        // Phase angle zero is new: the sun straight behind the moon.
        const sun: V = .{ @sin(phase), 0, @cos(phase) };
        for (0..azimuths) |iy| {
            const azimuth = std.math.pi * @as(f64, @floatFromInt(iy)) / (azimuths - 1);
            for (0..angles) |ix| {
                const u = @as(f64, @floatFromInt(ix)) / (angles - 1);
                const theta = std.math.degreesToRadians(reach_degrees * u * u);
                const ray: V = .{ @sin(theta) * @cos(azimuth), @sin(theta) * @sin(azimuth), @cos(theta) };
                const value: f16 = @floatCast(glow(ray, c, sun, up, east, r));
                out[(iz * azimuths + iy) * angles + ix] = .{ value, value, value, 1 };
            }
        }
    }
}

// `sky.slang`'s sum, in the same order.
fn glow(ray: V, c: V, sun: V, up: V, east: V, r: f64) f64 {
    var sum: f64 = 0;
    for (0..17) |k| {
        const ring_radius: f64 = if (k == 0) 0 else if (k < 7) 0.55 else 0.88;
        const ring_angle: f64 = if (k == 0) 0 else if (k < 7) @as(f64, @floatFromInt(k)) * (std.math.pi / 3.0) else @as(f64, @floatFromInt(k - 7)) * (std.math.pi / 5.0) + std.math.pi / 10.0;
        const at = [2]f64{ ring_radius * @cos(ring_angle), ring_radius * @sin(ring_angle) };
        const across = east * @as(V, @splat(at[0])) + up * @as(V, @splat(at[1]));
        const face_normal = across - c * @as(V, @splat(@sqrt(@max(1 - at[0] * at[0] - at[1] * at[1], 0))));
        const sun_cos = @max(dot(face_normal, sun), 0);
        const view_cos = @max(-dot(face_normal, c), 1.0e-4);
        const bright = 2 * sun_cos / (sun_cos + view_cos);
        const point = normalize(c + across * @as(V, @splat(r)));
        const apart = std.math.radiansToDegrees(std.math.atan2(length(cross(ray, point)), dot(ray, point)));
        sum += bright * (near * @exp(-apart / near_degrees) + far * @exp(-apart / far_degrees));
    }
    return sum / 17;
}

fn dot(a: V, b: V) f64 {
    return @reduce(.Add, a * b);
}

fn length(a: V) f64 {
    return @sqrt(dot(a, a));
}

fn normalize(a: V) V {
    return a / @as(V, @splat(length(a)));
}

fn cross(a: V, b: V) V {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}
