// The sun's shadow as up to four maps around the camera, and which of them is
// baked in a frame.
//
// One map fitted to the whole scene gives every caster the same texel, which
// over a kilometre is far too coarse near the eye. A near square follows the
// camera at the finest texel, two wider ones around it at coarser ones, and
// the last covers the whole scene sphere as the single map always did. A cascade
// as wide as the scene is no cascade at all, so a small scene keeps one map,
// fitted as before.
//
// Each cascade keeps two layers so the lookup can fade from the map before a
// bake to the one it made, exactly as the single map did. A cascade is baked
// when the sun has turned past `resample_degrees` since its bake, when the
// camera has walked a quarter of its square from the square's centre, or when
// the casters changed. At most one cascade is baked per frame, so no two bakes
// land in the same frame.
//
// No graphics API. The engine carries the result to the device.

const std = @import("std");
const resources = @import("lenore-resources");
const sun_shadow = @import("sun_shadow.zig");
const bounds = @import("bounds.zig");
const Frustum = @import("frustum.zig").Frustum;

const Aabb = resources.Aabb;
const Vec3 = resources.Vec3;
const SunShadowFit = sun_shadow.SunShadowFit;
const FitError = sun_shadow.FitError;

pub const max_cascades = 4;

// How far the camera may walk from a square's centre, as a share of the
// square's width, before the square is moved. A quarter leaves the camera at
// least a quarter of the width from every edge, and the lookup blends into the
// next cascade over the last tenth.
pub const recentre_share: f32 = 0.25;

// Which image a cascade is drawn into. The near cascade has the large map to
// itself; the coarser ones share the small one, two layers each.
pub const Image = enum { fine, coarse };

// What made a cascade wait for a bake. When several hold at once the
// earlier one is reported.
pub const BakeReason = enum {
    // Nothing was shown yet.
    first,
    // The sun turned past `resample_degrees`.
    turned,
    // The camera walked far enough to move the square.
    walked,
    // A new scene box changed the fit and nothing else did.
    reboxed,
    // Casters inside the map changed in place (`recast`).
    recast,
    // Every map was dropped (`invalidate`).
    invalidated,
};

pub const Settings = struct {
    // World widths of the three squares, nearest first. A width at or above
    // the scene sphere's diameter turns that cascade and every coarser one
    // into the single map around the scene.
    //
    // Provisional: 24 m gives a building-sized scene the texel a single map
    // had at 4096 (about 6 mm) wherever the player stands, 128 m keeps a shed's
    // shadow at about 6 cm across the yard at 2048, and 1024 m is the same
    // step again, eight times wider.
    widths: [max_cascades - 1]f32 = .{ 24, 128, 1024 },
    // The most cascades kept, at least one. Below what `widths` and the
    // scene give, the last one kept keeps its own width instead of growing
    // to the scene, and past it a point is lit: one coarse map over the
    // ground near the eye, as games with a single shadow distance draw.
    count: u32 = max_cascades,
    // The least time between two bakes of each cascade, nearest first, for
    // casters that changed in place. In flight a streamer changes the near
    // cascade's terrain in nearly every frame, and a bake is ~2.4 ms on the
    // 780M: a quarter second bounds that to a tenth of a millisecond a frame
    // on average, while a refined chunk's shadow arrives within a fade of it.
    // A wider square is touched by nearly every streamed change, and a
    // refined distant chunk moves its shadow by less than that square's
    // texel, so the coarser maps may lag by seconds. Provisional.
    recast_seconds: [max_cascades]f32 = .{ 0.25, 1, 4, 8 },
    fine_size: u32,
    coarse_size: u32,
};

pub const Cascade = struct {
    // The fit the layer at `layer` holds, null before the first bake.
    shown: ?SunShadowFit = null,
    // The fit the other layer holds, faded from after a bake.
    previous: ?SunShadowFit = null,
    // The fit waiting to be baked, if one is.
    target: ?SunShadowFit = null,
    // Set when the casters changed since `shown` was baked, so the next bake
    // fades from nothing. A bake only for the sun's turn or the square's move
    // keeps `shown` to fade from: both maps are corrected to the current sun
    // and differ only in their rasterization.
    invalid: bool = false,
    // Which of the cascade's two layers `shown` is in.
    layer: u32 = 0,
    // Seconds since `shown` was baked, while `previous` is faded from.
    fading: f32 = 0,
    // Frames `target` has waited, so a cascade passed over is served next.
    waiting: u32 = 0,
    image: Image = .fine,
    // The first of the cascade's two layers in its image.
    base_layer: u32 = 0,
    // The point the latest fit was centred on, so a new box can be fitted
    // around the same square without moving it.
    centre: Vec3 = .{ 0, 0, 0 },
    // Casters inside the shown map changed since it was baked (`recast`),
    // and the seconds since it was: it is baked again with the same fit once
    // `recast_after` seconds have passed, the cascade's `recast_seconds`.
    recast: bool = false,
    since_bake: f32 = 0,
    recast_after: f32 = 0,
    // Why `target` was set, for a caller counting what its bakes cost.
    reason: BakeReason = .first,
    // Zero for the cascade around the scene sphere, which never moves.
    width: f32 = 0,

    // The newer map's share of the lookup.
    pub fn share(self: *const Cascade) f32 {
        if (self.previous == null) return 1;
        return @min(1, self.fading / sun_shadow.fade_seconds);
    }

    // The layer of `shown`, and of `previous`, in the cascade's image.
    pub fn shownLayer(self: *const Cascade) u32 {
        return self.base_layer + self.layer;
    }

    pub fn previousLayer(self: *const Cascade) u32 {
        return self.base_layer + if (self.previous != null) 1 - self.layer else self.layer;
    }

    // The layer the next bake writes: the one not shown.
    pub fn bakeLayer(self: *const Cascade) u32 {
        return self.base_layer + if (self.shown != null) 1 - self.layer else self.layer;
    }

    // What a staleness test compares against: the fit about to be baked, or
    // the one shown.
    fn latest(self: *const Cascade) ?SunShadowFit {
        return self.target orelse self.shown;
    }
};

// The camera as the cascades fit it: the eye, the unit direction it looks
// along (zero to centre every square on the eye), and the tangent of the half
// angle to the corner of the image, `sqrt(tan_x^2 + tan_y^2)`.
pub const View = struct {
    eye: Vec3,
    forward: Vec3,
    spread: f32,

    // The centre of the bounding sphere of the slice from the eye to the
    // depth whose sphere is `width` across. With the far corners at
    // `spread * d` from the axis, the sphere through the eye and them is
    // centred at `d (1 + spread^2) / 2` when that is short of the far plane,
    // radius the same, and at the far plane's centre with radius
    // `spread * d` past it; either way the centre is `radius / max(spread, 1)`
    // along the view.
    pub fn sliceCentre(self: View, width: f32) Vec3 {
        const along = width / 2 / @max(self.spread, 1);
        return self.eye + self.forward * @as(Vec3, @splat(along));
    }
};

fn sameFit(a: SunShadowFit, b: SunShadowFit) bool {
    for (0..4) |row| {
        if (@reduce(.Or, a.view_proj[row] != b.view_proj[row])) return false;
    }
    return a.depth_span == b.depth_span;
}

pub const SunCascades = struct {
    cascades: [max_cascades]Cascade = @splat(.{}),
    count: u32 = 0,
    // The box the fits were made for. Another one may change each fit, so
    // each is computed again; a shown map stays shown and is faded from, as
    // when the sun turns. Dropping the maps instead left the scene unshadowed
    // until each cascade had baked again, one a frame: a streamed world that
    // moves its box with the camera flashed lit for up to three frames.
    scene: Aabb = .{ .min = .{ 0, 0, 0 }, .max = .{ 0, 0, 0 } },

    // `refitView` around one point: every cascade's square centred on `at`.
    pub fn refit(self: *SunCascades, scene: Aabb, toward: Vec3, at: Vec3, settings: Settings) FitError!void {
        return self.refitView(scene, toward, .{ .eye = at, .forward = .{ 0, 0, 0 }, .spread = 1 }, settings);
    }

    // Brings every cascade up to the sun at `toward` and the camera `view`.
    // A cascade that needs a new fit is given one as its target; nothing is
    // baked here. `toward` needs no particular length.
    //
    // Each square is centred on the bounding sphere of the slice of the view
    // the cascade can hold, as cascaded shadow maps fit theirs, and not on
    // the eye: a square around the eye in the sun's frame lies on the ground
    // where the eye's own shadow would fall, the eye's height times the
    // cotangent of the sun's elevation away, which from 30 m up in a 40
    // degree sun left the near cascades beside what the camera saw.
    pub fn refitView(self: *SunCascades, scene: Aabb, toward: Vec3, view: View, settings: Settings) FitError!void {
        const sphere = bounds.sphereAroundAabb(scene);
        const diameter = 2 * sphere.radius;
        var count: u32 = 1;
        for (settings.widths) |width| {
            if (width >= diameter) break;
            count += 1;
        }
        const capped = settings.count >= 1 and settings.count < count;
        if (capped) count = settings.count;
        const last_width = if (capped) settings.widths[count - 1] else 0;

        const reboxed = !@reduce(.And, self.scene.min == scene.min) or !@reduce(.And, self.scene.max == scene.max);
        self.scene = scene;
        if (self.count != count or self.cascades[count - 1].width != last_width) {
            self.* = .{ .count = count, .scene = scene };
            for (self.cascades[0..count], 0..) |*cascade, index| {
                const last = index + 1 == count;
                cascade.width = if (last) last_width else settings.widths[index];
                cascade.recast_after = settings.recast_seconds[index];
                cascade.image = if (index == 0) .fine else .coarse;
                cascade.base_layer = if (index == 0) 0 else @intCast((index - 1) * 2);
            }
        }

        for (self.cascades[0..count]) |*cascade| {
            const size = if (cascade.image == .fine) settings.fine_size else settings.coarse_size;
            var unchanged = false;
            var reason: BakeReason = .first;
            if (cascade.latest()) |latest| {
                const turned = latest.stale(toward);
                const walked = cascade.width > 0 and latest.lateralDistance(view.sliceCentre(cascade.width)) > cascade.width * recentre_share;
                if (!turned and !walked and !reboxed) continue;
                unchanged = !turned and !walked;
                reason = if (turned) .turned else if (walked) .walked else .reboxed;
            }
            const centre = if (unchanged) cascade.centre else view.sliceCentre(cascade.width);
            const fit = if (cascade.width > 0)
                try SunShadowFit.computeCascade(scene, toward, size, cascade.width, centre)
            else
                try SunShadowFit.compute(sphere, toward, size);
            // A new box that leaves this cascade's fit as it was needs no bake.
            if (unchanged and sameFit(cascade.latest().?, fit)) continue;
            cascade.target = fit;
            cascade.centre = centre;
            cascade.reason = reason;
        }
    }

    // Every cascade is baked again with the fit it shows: the casters moved,
    // the bias changed, or shadows came back on after frames in which nothing
    // kept the maps current. Nothing is faded across it.
    pub fn invalidate(self: *SunCascades) void {
        for (self.cascades[0..self.count]) |*cascade| {
            if (cascade.latest()) |latest| cascade.target = latest;
            cascade.reason = if (cascade.shown == null) .first else .invalidated;
            cascade.invalid = true;
            cascade.previous = null;
        }
    }

    // Moves every fade on by `delta` seconds and lets an older map go once
    // its fade is done.
    pub fn advance(self: *SunCascades, delta: f32) void {
        for (self.cascades[0..self.count]) |*cascade| {
            cascade.since_bake += delta;
            if (cascade.recast and cascade.target == null and cascade.since_bake >= cascade.recast_after) {
                if (cascade.shown) |shown| cascade.target = shown;
                cascade.reason = .recast;
                cascade.recast = false;
            }
            if (cascade.previous == null) continue;
            cascade.fading += delta;
            if (cascade.fading >= sun_shadow.fade_seconds) cascade.previous = null;
        }
    }

    // Casters inside `box` changed without moving, as a streamed world's do
    // when a chunk's detail changes: every cascade whose map covers part of
    // the box is baked again with the fit it shows, faded to from the map it
    // replaces, at most once per its `recast_seconds`.
    pub fn recast(self: *SunCascades, box: Aabb) void {
        for (self.cascades[0..self.count]) |*cascade| {
            const fit = cascade.latest() orelse continue;
            if (Frustum.fromViewProj(fit.view_proj).intersectsAabb(box)) cascade.recast = true;
        }
    }

    // The cascade to bake next: the waiting one that has waited longest, the
    // finer on a tie, or the near one when none waits. A frame orders its
    // casters for this one before it knows whether casters moved, which would
    // make every cascade wait.
    pub fn candidate(self: *const SunCascades) u32 {
        var chosen: ?u32 = null;
        for (self.cascades[0..self.count], 0..) |*cascade, index| {
            if (cascade.target == null) continue;
            if (chosen) |best| {
                if (cascade.waiting <= self.cascades[best].waiting) continue;
            }
            chosen = @intCast(index);
        }
        return chosen orelse 0;
    }

    // Bakes cascade `index` if it waits, and makes every other waiting one
    // wait a frame more, so casters that move in every frame still bake
    // every cascade in turn rather than the near one alone. False when it did not
    // wait.
    pub fn serve(self: *SunCascades, index: u32) bool {
        if (self.cascades[index].target == null) return false;
        for (self.cascades[0..self.count], 0..) |*cascade, other| {
            if (cascade.target != null and other != index) cascade.waiting += 1;
        }
        self.baked(index);
        return true;
    }

    // `candidate` and `serve` together, for a caller that orders nothing
    // between them: the cascade baked, or null when none waited.
    pub fn next(self: *SunCascades) ?u32 {
        const index = self.candidate();
        return if (self.serve(index)) index else null;
    }

    // Records that cascade `index` was baked with its target into
    // `bakeLayer`, which becomes the layer shown.
    pub fn baked(self: *SunCascades, index: u32) void {
        const cascade = &self.cascades[index];
        const target = cascade.target orelse return;
        if (cascade.shown) |shown| {
            cascade.previous = if (cascade.invalid) null else shown;
            cascade.layer = 1 - cascade.layer;
        } else cascade.previous = null;
        cascade.shown = target;
        cascade.target = null;
        cascade.invalid = false;
        cascade.fading = 0;
        cascade.waiting = 0;
        cascade.since_bake = 0;
    }

    pub fn active(self: *const SunCascades) []const Cascade {
        return self.cascades[0..self.count];
    }
};
