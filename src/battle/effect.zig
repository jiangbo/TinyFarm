const std = @import("std");
const zhu = @import("zhu");
const State = @import("State.zig");

const Vector2 = zhu.Vector2;
const Emitter = zhu.extend.effect.Emitter;
const Group = zhu.extend.effect.EmitterGroup;
const Kind = enum { hit, fire, thunder, heal };
const Config = struct {
    sound: zhu.audio.Name,
    scale: f32,
    offsetY: f32,
    particles: Group.Config,
    plumes: Group.Config = .{ .layers = &.{} },
};
const configs = zhu.enums.array.fromFields(Kind, Config, @import("effect.zon"));
const capacity = blk: {
    var particles: usize = 0;
    var emitters: usize = 0;
    for (configs.values) |config| {
        const count = config.particles.capacity() + config.plumes.capacity();
        const layers = config.particles.layers.len + config.plumes.layers.len;
        particles = @max(particles, count);
        emitters = @max(emitters, layers);
    }
    break :blk .{ .particles = particles, .emitters = emitters };
};

// 治疗星光最长约 1.7 秒。3 倍速下，带特效的动作最短 0.24 秒。
var instances: [8]Instance = @splat(.{});
var random = std.Random.DefaultPrng.init(42);

pub fn init() void {
    for (configs.values) |config| zhu.sound.fetch(config.sound);
}

pub fn enter() void {
    for (&instances) |*instance| instance.kind = null;
}

pub fn play(result: State.Result, position: Vector2, elapsed: f32) void {
    const kind: Kind = switch (result.action) {
        .attack => .hit,
        .skill => |skill| switch (skill.id) {
            .attack => .hit,
            .bash => if (result.target.?.hpChange < 0) .hit else return,
            .fire_1 => .fire,
            .thunder_1 => .thunder,
            .heal_1 => .heal,
            .poison_spit => return,
        },
        .guard, .escape, .item => return,
    };
    const config = configs.get(kind);
    zhu.sound.play(config.sound);
    for (&instances) |*instance| {
        if (instance.kind != null) continue;
        instance.begin(kind, config, position);
        instance.update(elapsed);
        return;
    }
    unreachable;
}

pub fn update(delta: f32) void {
    for (&instances) |*instance| {
        if (instance.kind != null) instance.update(delta);
    }
}

pub fn draw() void {
    for (&instances) |*instance| {
        if (instance.kind) |kind| instance.draw(kind);
    }
}

const Instance = struct {
    kind: ?Kind = null,
    origin: Vector2 = undefined,
    clock: zhu.FixedStep = undefined,
    particles: [capacity.particles]zhu.extend.effect.Particle = undefined,
    emitters: [capacity.emitters]Emitter = undefined,
    group: Group = undefined,
    plumes: Group = undefined,
    ribbons: [6]Vector2 = undefined,

    fn begin(self: *Instance, kind: Kind, config: Config, position: Vector2) void {
        self.kind = kind;
        self.origin = position.addY(config.offsetY);
        self.clock = .{ .maxSteps = 120 };
        const rng = random.random();
        const seed = rng.int(u64);
        self.group = .init(&self.particles, &self.emitters, seed, config.particles);
        const rest = self.particles[config.particles.capacity()..];
        const unused = self.emitters[self.group.emitters.len..];
        self.plumes = .init(rest, unused, rng.int(u64), config.plumes);
        const count = self.group.emitters.len + self.plumes.emitters.len;
        for (self.emitters[0..count]) |*emitter| {
            emitter.options.additive = true;
            switch (emitter.options.visual) {
                .image => |*image| image.filter = .linear,
                .frames => |*ref| ref.frames.filter = .linear,
                else => unreachable,
            }
        }
        if (kind == .thunder) {
            // 前两层是冲击波和火花。四道闪电各取一帧，末层播放完整序列。
            for (self.group.emitters[2..6], 0..) |*bolt, i| {
                const frames = bolt.options.visual.frames.frames;
                bolt.options.visual = .{ .image = frames.get(@intCast(i)) };
            }
        }
        if (kind == .heal) {
            for (&self.ribbons) |*origin| {
                const angle = rng.float(f32) * std.math.tau;
                const length = 9.5 * (1 + rng.float(f32));
                origin.* = Vector2.fromRadians(angle).scale(length);
            }
        }
        self.group.play(.zero);
        self.plumes.play(.zero);
    }

    fn update(self: *Instance, delta: f32) void {
        const step = self.clock.interval;
        for (0..self.clock.update(delta)) |_| {
            self.group.update(.zero, step);
            if (self.kind == .fire) {
                // 每帧两种颜色共用一个发射中心，底火和火星保持原位。
                const rng = random.random();
                const x = rng.float(f32) * 2 - 1;
                const y = 3 + rng.float(f32) * 2;
                self.plumes.update(.xy(x, y), step);
            }
            if (self.group.isDone() and self.plumes.isDone()) {
                self.kind = null;
                return;
            }
        }
    }

    fn draw(self: *const Instance, kind: Kind) void {
        const start = zhu.batch.vertexCount();
        if (kind == .heal) {
            const layers = self.group.emitters;
            layers[0].draw();
            const frame: usize = @intFromFloat(self.group.time.? * 60);
            for (self.ribbons) |origin| drawHealRibbon(origin, frame);
            drawHealStars(&layers[1]);
        } else {
            self.plumes.draw();
            self.group.draw();
        }
        zhu.batch.modifyVertices(start, null, .{
            .scale = configs.get(kind).scale,
            .offset = self.origin,
        });
    }
};

fn healFade(remaining: f32) f32 {
    const t = std.math.clamp(1 - remaining / 20, 0, 1);
    const a = @tan(15.0 * std.math.pi / 180.0);
    const b = @tan(75.0 * std.math.pi / 180.0);
    return 1 - t * (a + t * (3 - 2 * a - b + t * (a + b - 2)));
}

fn drawHealStars(stars: *const Emitter) void {
    // 两张图共用图集，在同一粒子上绘制星光和光晕，回收换位不影响配对。
    const glow = zhu.image(.@"battle/particle").withFilter(.linear);
    const starColor = zhu.Color.rgba(136, 255, 140, 128);
    const glowColor = zhu.Color.rgba(75, 255, 125, 64);
    for (stars.buffer[0..stars.count]) |star| {
        // 用不随年龄变化的寿命和水平速度重现同一颗星的随机参数。
        const key = [2]f32{ star.life, star.velocity.x };
        var generator = std.Random.DefaultPrng.init(@bitCast(key));
        const rng = generator.random();
        const initial = rng.float(f32) * 16 - 8;
        const velocity = rng.float(f32) - 0.5;
        const age = star.age * 60;
        const scale = initial + age * velocity;
        zhu.batch.drawImage(stars.options.visual.image, star.position, .{
            .anchor = .center,
            .size = .all(0.1 * @abs(scale)),
            .color = starColor.scaleAlpha(healFade(star.life * 60 - age)),
            .additive = true,
            .snap = .none,
        });

        // 光晕只继承星光的初始缩放，先于星光淡出。
        const life = 48 + rng.float(f32) * 4;
        if (age >= life) continue;
        const halo = initial * (rng.float(f32) * 12 - 4);
        zhu.batch.drawImage(glow, star.position, .{
            .anchor = .center,
            .size = .all(0.1 * @abs(halo)),
            .color = glowColor.scaleAlpha(healFade(life - age)),
            .additive = true,
            .snap = .none,
        });
    }
}

// 用 HealAll1 的深度曲线控制光带的横向弯曲。
fn drawHealRibbon(origin: Vector2, at: usize) void {
    const depth = [_]f32{
        1.12228,  1.00267,  0.72328, 0.24006, -0.23453, -0.57944,
        -0.61675, -0.09148, 0.60943, 0.94622, 0.97512,  0.69500,
        0.36342,  0.10328,  0.00490,
    };
    const first = at -| (depth.len - 1);
    const last: usize = @min(at, depth.len - 1);
    if (first >= last) return;

    const axis = origin.normalize();
    const normal = Vector2.xy(-axis.y, axis.x);
    const image = zhu.image(.@"battle/particle").withFilter(.linear);
    const half = image.size.x * 0.5;
    const segments: f32 = @floatFromInt(last - first);
    const green = zhu.Color.rgba(0, 255, 0, 64);
    const core = zhu.Color.rgba(0, 255, 0, 128);
    var prev: [3]Vector2 = undefined;
    var prevColors: [3]zhu.Color = undefined;
    var prevY: f32 = 0;
    for (first..last + 1) |i| {
        const u = @as(f32, @floatFromInt(i - first)) / segments;
        const peak = 1 - @abs(2 * u - 1);
        const radius = std.math.lerp(@as(f32, 0.05), 0.5, @min(1, 2 * u));
        const t = @as(f32, @floatFromInt(i + 1)) / depth.len;
        const center = origin.scale(1 - t).add(normal.scale(depth[i]));
        const edge = normal.scale(radius);
        const row = [3]Vector2{ center.sub(edge), center, center.add(edge) };
        const colors = [3]zhu.Color{
            green.mix(.rgba(0, 255, 19, 64), 1 - peak),
            core.mix(.rgba(254, 255, 254, 128), peak),
            green,
        };
        const y = u * image.size.y;
        if (i > first) {
            // 左右两半共用亮芯，沿光带长度分段采样。
            for (0..2) |k| {
                const min = Vector2.xy(@as(f32, @floatFromInt(k)) * half, prevY);
                const part = image.sub(.init(min, .xy(half, y - prevY)));
                zhu.batch.drawQuad(part, .{
                    .topLeft = prev[k],
                    .topRight = prev[k + 1],
                    .bottomLeft = row[k],
                    .bottomRight = row[k + 1],
                }, .{
                    .colors = .{
                        .topLeft = prevColors[k],
                        .topRight = prevColors[k + 1],
                        .bottomLeft = colors[k],
                        .bottomRight = colors[k + 1],
                    },
                    .additive = true,
                    .snap = .none,
                });
            }
        }
        prev = row;
        prevColors = colors;
        prevY = y;
    }
}
