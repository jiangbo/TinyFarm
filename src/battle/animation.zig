const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");
const component = @import("../component.zig");
const resource = @import("../resource.zig");
const State = @import("State.zig");
const effect = @import("effect.zig");
const spawn = @import("spawn.zig");
const DamagePopup = spawn.DamagePopup;

const Vector2 = zhu.Vector2;
const Color = zhu.Color;
const pi = std.math.pi;
const settings = &resource.settings.battle;

const Timing = struct {
    const windup = 0.08;
    const lunge = 0.14;

    motion: enum { attack, cast, item, escape },
    impact: f32,
    duration: f32,

    fn forAction(action: State.Action) Timing {
        const attack: Timing = .{
            .motion = .attack,
            .impact = windup + lunge,
            .duration = 0.72,
        };
        const cast: Timing = .{
            .motion = .cast,
            .impact = 0.92 * 0.55,
            .duration = 0.92,
        };
        return switch (action) {
            .attack => attack,
            .skill => |skill| switch (skill.id) {
                .attack, .bash => attack,
                .fire_1, .thunder_1 => .{
                    .motion = .cast,
                    .impact = 0.46,
                    .duration = 0.92,
                },
                .heal_1 => .{ .motion = .cast, .impact = 0.42, .duration = 0.84 },
                .poison_spit => cast,
            },
            .guard => cast,
            .item => .{ .motion = .item, .impact = 0.16, .duration = 0.46 },
            .escape => .{ .motion = .escape, .impact = 0.16, .duration = 0.46 },
        };
    }
};

const Timeline = struct {
    timing: Timing,
    result: State.Result,
    forward: Vector2,
    elapsed: f32 = 0,

    fn targetFor(self: Timeline, side: spawn.Side, index: usize) ?State.Result.Target {
        const target = self.result.target orelse return null;
        if (target.side != side or target.index != index) return null;
        return target;
    }
};

var current: ?Timeline = null;
const fadeTime = 0.35;

pub fn enter() void {
    current = null;
}

pub fn active() bool {
    return current != null;
}

pub fn nextTurn() ?State.NextTurn {
    const timeline = current orelse return null;
    return timeline.result.next;
}

pub fn begin(world: *const ecs.World, state: *const State, result: State.Result) void {
    const actor = state.order()[state.currentTurn];
    const timing = Timing.forAction(result.action);
    var forward = Vector2.xy(if (actor.side == .party) -14 else 14, 0);
    if (result.target) |target| {
        if (target.side != actor.side or target.index != actor.index) {
            const from = position(world, actor.side, actor.index);
            const delta = position(world, target.side, target.index).sub(from);
            const distance = delta.length();
            var step: f32 = 14;
            if (timing.motion == .attack) {
                step = std.math.clamp(distance * 0.34, 18, 64);
            }
            forward = delta.scale(step / distance);
        }
    }
    current = .{ .timing = timing, .result = result, .forward = forward };
}

// 血条在动作结束后仍可继续显示，选中目标时保持不透明。
pub fn updateHealthBar(world: *ecs.World, delta: f32) void {
    const target = world.current(spawn.Targeted);
    if (target) |entity| _ = spawn.healthBar(world, entity);

    var query = world.query(.{spawn.HealthBar}).reverse();
    while (query.next()) |row| {
        const bar = row.getPtr(spawn.HealthBar);
        bar.remaining -= delta;
        if (row.entity == target) {
            bar.remaining = @max(bar.remaining, fadeTime);
        } else if (bar.remaining <= 0) {
            world.remove(row.entity, spawn.HealthBar);
        }
    }
}

pub fn updateMoves(world: *ecs.World) void {
    var query = world.query(.{ zhu.Timer, zhu.motion.Move, spawn.Visual });
    while (query.next()) |row| {
        const timer, const move = row.gets(.{ zhu.Timer, zhu.motion.Move });
        row.getPtr(spawn.Visual).offset = move.sample(timer.progress());
    }
}

pub fn updateFades(world: *ecs.World) void {
    var query = world.query(.{ zhu.Timer, zhu.motion.Fade, spawn.Visual });
    while (query.next()) |row| {
        const timer, const fade = row.gets(.{ zhu.Timer, zhu.motion.Fade });
        row.getPtr(spawn.Visual).alpha = fade.sample(timer.progress());
    }
}

pub fn updateZooms(world: *ecs.World) void {
    var query = world.query(.{ zhu.Timer, zhu.motion.Zoom, spawn.Visual });
    while (query.next()) |row| {
        const timer, const zoom = row.gets(.{ zhu.Timer, zhu.motion.Zoom });
        row.getPtr(spawn.Visual).scale = zoom.sample(timer.progress());
    }
}

// 只在动作结束的那一帧交回行动结果。
pub fn update(world: *ecs.World, delta: f32) ?State.Result {
    const timeline = if (current) |*value| value else return null;
    const speed = settings.animationSpeed();
    const impact = timeline.timing.impact;
    const before = timeline.elapsed;
    timeline.elapsed += delta * speed;
    if (before < impact and timeline.elapsed >= impact) {
        // 命中后的粒子、飘字和血条都按实际时间播放。
        const elapsed = (timeline.elapsed - impact) / speed;
        onImpact(world, timeline.result, elapsed);
    }
    if (timeline.elapsed < timeline.timing.duration) return null;
    const result = timeline.result;
    current = null;
    return result;
}

fn onImpact(world: *ecs.World, result: State.Result, elapsed: f32) void {
    const target = result.target orelse return;
    const units = world.getResourcePtr(spawn.Units);
    const entity = units.get(target.side, target.index);
    const anchor = world.get(entity, component.Position);
    effect.play(result, anchor, elapsed);
    if (target.hpChange == 0) return;
    if (spawn.healthBar(world, entity)) |bar| bar.remaining = 2 + fadeTime;
    if (!settings.showDamagePopup) return;
    spawn.damagePopup(world, anchor, target.hpChange, elapsed);
}

// 结算已写入真实 HP，命中前只有目标需要回显旧值。
pub fn hp(state: *const State, side: spawn.Side, index: usize) i32 {
    const value = state.hp(side, index);
    const timeline = current orelse return value;
    if (timeline.elapsed >= timeline.timing.impact) return value;
    const target = timeline.targetFor(side, index) orelse return value;
    return value - target.hpChange;
}

const Pose = struct {
    offset: Vector2 = .zero,
    option: zhu.batch.Option = .{},

    fn move(self: *Pose, timeline: Timeline) void {
        const elapsed = timeline.elapsed;
        const forward = timeline.forward;
        const duration = timeline.timing.duration;
        switch (timeline.timing.motion) {
            .attack => {
                var seq = zhu.motion.Sequence.init(elapsed);
                if (seq.step(Timing.windup)) |p| {
                    const prepare = p.ease(.smoothstep);
                    self.offset = forward.scale(prepare.scale(-0.2));
                    self.option.scale = .all(prepare.mix(1, 1.015));
                } else if (seq.step(Timing.lunge)) |p| {
                    const lunge = p.ease(.smoothstep);
                    const jump = lunge.pulse();
                    const distance = lunge.mix(-0.2, 1);
                    self.offset = forward.scale(distance).addY(jump.scale(-8));
                    self.option.scale = .all(jump.mix(1, 1.03));
                } else if (seq.step(0.20)) |p| {
                    self.offset = forward.scale(p.ease(.smoothstep).mix(1, 0));
                }
            },
            .cast => {
                const t = elapsed / duration;
                const step = @min(t / 0.30, (1 - t) / 0.24);
                const pulse = zhu.motion.Progress.init(t).pulse();
                self.offset = forward.scale(zhu.applyEase(.smoothstep, step));
                self.offset.y += pulse.scale(-2);
                self.option.scale = .all(pulse.mix(1, 1.018));
                self.option = self.option.withFloatColor(1.08, 1.05, 1.18, 1);
            },
            .item => {
                const pulse = zhu.motion.Progress.init(elapsed / duration).pulse();
                self.offset.y = pulse.scale(-4);
                self.option.scale = .all(pulse.mix(1, 1.035));
            },
            .escape => {
                const time = zhu.motion.Progress.init(elapsed / duration);
                const pulse = time.pulse();
                if (timeline.result.next == .escaped) {
                    self.offset.x = time.scale(36);
                } else {
                    self.offset.x = pulse.scale(16);
                }
                self.option.scale = .all(pulse.mix(1, 1.035));
            },
        }
    }
};

pub fn pose(state: *const State, side: spawn.Side, index: usize) Pose {
    var result: Pose = .{};
    var fall = zhu.motion.Progress.init(1);
    var flash = false;
    if (current) |timeline| {
        const actor = state.order()[state.currentTurn];
        if (actor.side == side and actor.index == index) {
            result.move(timeline);
        }
        if (timeline.targetFor(side, index)) |target| {
            const timing = timeline.timing;
            const t = (timeline.elapsed - timing.impact) / 0.30;
            const hit = target.hpChange < 0 or target.addedStatus != null;
            if (t >= 0 and t <= 1 and hit) {
                const direction: f32 = if (@sin(t * pi * 10) >= 0) 1 else -1;
                result.offset.x += direction * (1 - t) * 7;
                flash = true;
            }
            const start = @max(0.36, timing.impact);
            fall = zhu.motion.Progress.range(start, timing.duration, timeline.elapsed)
                .ease(.smoothstep);
        }
    }
    if (hp(state, side, index) <= 0) {
        result.offset.y += fall.scale(10);
        result.option.radian = fall.scale(pi / 2.0);
        const base = if (flash) Color.rgb(151, 64, 73) else Color.rgb(115, 122, 140);
        result.option.color = base.scaleAlpha(0.65 * fall.mix(1, 0.38));
    } else if (flash) {
        result.option = result.option.withFloatColor(1.32, 0.52, 0.52, 1);
    }
    return result;
}

pub fn drawHealthBars(world: *const ecs.World, state: *const State) void {
    const units = world.getResourcePtr(spawn.Units);
    const enemies = units.enemies[0..state.unitCount(.enemy)];
    const target = world.current(spawn.Targeted);
    const maxHp: f32 = @floatFromInt(state.enemyTroop.enemy().stats.mhp);
    for (enemies, 0..) |entity, index| {
        const bar = world.get(entity, ?spawn.HealthBar) orelse continue;
        const alpha = @min(1, bar.remaining / fadeTime);
        const sprite = world.getPtr(entity, spawn.Sprite);
        const top = world.get(entity, component.Position).addY(sprite.offset.y);
        const rect = zhu.Rect.init(top.add(.xy(-16, -5)), .xy(32, 5));
        var border = Color.rgba(5, 8, 10, 217);
        if (entity == target) border = .rgb(255, 235, 122);
        zhu.batch.drawShape(rect, .{ .color = border.scaleAlpha(alpha) });

        var fill = rect.pad(.all(1));
        const background = Color.rgba(5, 6, 8, 158);
        zhu.batch.drawShape(fill, .{ .color = background.scaleAlpha(alpha) });
        const ratio = healthRatio(state, index, maxHp);
        if (ratio <= 0) continue;
        fill.size.x *= ratio;
        var color = Color.rgb(56, 219, 82);
        if (ratio <= 0.5) color = .rgb(250, 199, 56);
        if (ratio <= 0.25) color = .rgb(242, 46, 36);
        zhu.batch.drawShape(fill, .{ .color = color.scaleAlpha(alpha) });
    }
}

fn healthRatio(state: *const State, index: usize, maxHp: f32) f32 {
    const value: f32 = @floatFromInt(hp(state, .enemy, index));
    const ratio = value / maxHp;
    const timeline = current orelse return ratio;
    const sinceHit = timeline.elapsed - timeline.timing.impact;
    if (sinceHit < 0) return ratio;
    const target = timeline.targetFor(.enemy, index) orelse return ratio;
    const change: f32 = @floatFromInt(target.hpChange);
    const previous = ratio - change / maxHp;
    const step = sinceHit / settings.animationSpeed() * 10;
    return zhu.approach(previous, ratio, step);
}

pub fn drawPopups(world: *const ecs.World) void {
    const components = .{ DamagePopup, component.Position, spawn.Visual };
    var query = world.queryBy(zhu.Timer, components, .{});
    while (query.next()) |row| {
        const popup, const anchor, const visual = row.gets(components);
        const pos = anchor.add(visual.offset);
        zhu.text.draw(popup.buffer[0..popup.len], pos, .{
            .anchor = .center,
            .color = popup.color.scaleAlpha(visual.alpha),
            .scale = zhu.text.sizeToScale(20).scale(visual.scale),
            .shadow = .{ .color = .rgba(5, 5, 8, 199) },
        });
    }
}

fn position(world: *const ecs.World, side: spawn.Side, index: usize) Vector2 {
    const units = world.getResourcePtr(spawn.Units);
    return world.get(units.get(side, index), component.Position);
}
