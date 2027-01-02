const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");
const component = @import("../component.zig");
const resource = @import("../resource.zig");
const State = @import("State.zig");
const effect = @import("effect.zig");
const spawn = @import("spawn.zig");
const widget = zhu.extend.widget;
const DamagePopup = spawn.DamagePopup;

const Vector2 = zhu.Vector2;
const Color = zhu.Color;
const pi = std.math.pi;
const settings = &resource.settings.battle;

const layout: struct {
    turnOrder: struct {
        position: zhu.Vector2,
        step: f32,
        frame: widget.Panel,
        actedTint: zhu.Color,
        koTint: zhu.Color,
        enemyBorder: zhu.Color,
        currentBorder: zhu.Color,
        currentOffset: zhu.Vector2,
        badge: widget.Panel,
        number: widget.Label,
    },
} = @import("render.zon");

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
    actor: ecs.Entity,
    target: ?ecs.Entity,
    timing: Timing,
    result: State.Result,
    forward: Vector2,
    elapsed: f32 = 0,

    fn targetFor(self: *const Timeline, entity: ecs.Entity) ?State.Result.Target {
        if (self.target != entity) return null;
        return self.result.target;
    }
};

var current: ?Timeline = null;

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

pub fn begin(state: *const State, result: State.Result) void {
    const actor = state.currentActor();
    const timing = Timing.forAction(result.action);
    var target: ?ecs.Entity = null;
    var forward = Vector2.xy(if (state.sideOf(actor) == .party) -14 else 14, 0);
    if (result.target) |dest| {
        const entity = state.entity(dest.side, dest.index);
        target = entity;
        if (entity != actor) {
            const from = state.world.get(actor, component.Position);
            const delta = state.world.get(entity, component.Position).sub(from);
            const distance = delta.length();
            var step: f32 = 14;
            if (timing.motion == .attack) {
                step = std.math.clamp(distance * 0.34, 18, 64);
            }
            forward = delta.scale(step / distance);
        }
    }
    current = .{
        .actor = actor,
        .target = target,
        .timing = timing,
        .result = result,
        .forward = forward,
    };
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
        onImpact(world, timeline, elapsed);
    }
    if (timeline.elapsed < timeline.timing.duration) return null;
    const result = timeline.result;
    current = null;
    return result;
}

fn onImpact(world: *ecs.World, timeline: *const Timeline, elapsed: f32) void {
    const entity = timeline.target orelse return;
    const anchor = world.get(entity, component.Position);
    effect.play(timeline.result, anchor, elapsed);
    const change = timeline.result.target.?.hpChange;
    if (change == 0) return;
    if (spawn.healthBar(world, entity)) |bar| {
        bar.remaining = 2 + spawn.HealthBar.fadeTime;
    }
    if (!settings.showDamagePopup) return;
    spawn.damagePopup(world, anchor, change, elapsed);
}

// 结算已写入真实 HP，命中前只有目标需要回显旧值。
pub fn hp(entity: ecs.Entity, value: i32) i32 {
    const timeline = current orelse return value;
    if (timeline.elapsed >= timeline.timing.impact) return value;
    const target = timeline.targetFor(entity) orelse return value;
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

pub fn pose(entity: ecs.Entity, alive: bool) Pose {
    var result: Pose = .{};
    var fall = zhu.motion.Progress.init(1);
    var flash = false;
    if (current) |timeline| {
        if (timeline.actor == entity) result.move(timeline);
        if (timeline.targetFor(entity)) |target| {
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
    if (!alive) {
        result.offset.y += fall.scale(10);
        result.option.radian = fall.scale(pi / 2.0);
        const base = if (flash) Color.rgb(151, 64, 73) else Color.rgb(115, 122, 140);
        result.option.color = base.scaleAlpha(0.65 * fall.mix(1, 0.38));
    } else if (flash) {
        result.option = result.option.withFloatColor(1.32, 0.52, 0.52, 1);
    }
    return result;
}

pub fn draw(world: *const ecs.World) void {
    effect.draw();
    drawHealthBars(world);
    drawPopups(world);
    drawTurnOrder(world);
}

fn drawHealthBars(world: *const ecs.World) void {
    const target = world.current(spawn.Targeted);
    var query = world.query(.{ spawn.HealthBar, component.Position, spawn.Vitals });
    while (query.next()) |row| {
        const bar = row.get(spawn.HealthBar);
        const alpha = @min(1, bar.remaining / spawn.HealthBar.fadeTime);
        const top = row.get(component.Position).addY(bar.offsetY);
        const rect = zhu.Rect.init(top.add(.xy(-16, -5)), .xy(32, 5));
        var border = Color.rgba(5, 8, 10, 217);
        if (row.entity == target) border = .rgb(255, 235, 122);
        zhu.batch.drawShape(rect, .{ .color = border.scaleAlpha(alpha) });

        var fill = rect.pad(.all(1));
        const background = Color.rgba(5, 6, 8, 158);
        zhu.batch.drawShape(fill, .{ .color = background.scaleAlpha(alpha) });
        const ratio = healthRatio(row.entity, row.get(spawn.Vitals));
        if (ratio <= 0) continue;
        fill.size.x *= ratio;
        var color = Color.rgb(56, 219, 82);
        if (ratio <= 0.5) color = .rgb(250, 199, 56);
        if (ratio <= 0.25) color = .rgb(242, 46, 36);
        zhu.batch.drawShape(fill, .{ .color = color.scaleAlpha(alpha) });
    }
}

fn healthRatio(entity: ecs.Entity, vitals: spawn.Vitals) f32 {
    const maxHp: f32 = @floatFromInt(vitals.maxHp);
    const value: f32 = @floatFromInt(hp(entity, vitals.hp));
    const ratio = value / maxHp;
    const timeline = current orelse return ratio;
    const sinceHit = timeline.elapsed - timeline.timing.impact;
    if (sinceHit < 0) return ratio;
    const target = timeline.targetFor(entity) orelse return ratio;
    const change: f32 = @floatFromInt(target.hpChange);
    const previous = ratio - change / maxHp;
    const step = sinceHit / settings.animationSpeed() * 10;
    return zhu.approach(previous, ratio, step);
}

fn drawPopups(world: *const ecs.World) void {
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

fn drawTurnOrder(world: *const ecs.World) void {
    const style = layout.turnOrder;
    var pos = style.position;
    const actor = world.current(spawn.Turn);
    var acted = actor != null;
    const order, _ = world.slice(spawn.Turn);
    for (order) |entity| {
        const enemy = world.get(entity, ?spawn.Enemy);
        var frame = style.frame;
        const isCurrent = entity == actor;
        if (isCurrent) acted = false;
        const origin = if (isCurrent) pos.add(style.currentOffset) else pos;
        var tint: Color = .white;
        const vitals = world.get(entity, spawn.Vitals);
        if (hp(entity, vitals.hp) <= 0) {
            tint = style.koTint;
        } else if (acted) {
            tint = style.actedTint;
        } else if (isCurrent) {
            frame.paint.border.?.color = style.currentBorder;
        } else if (enemy != null) {
            frame.paint.border.?.color = style.enemyBorder;
        }
        frame.draw(origin);
        const portrait = frame.rect(origin).pad(.all(frame.paint.border.?.width));
        const image = world.get(entity, spawn.Portrait).image;
        zhu.batch.drawImageRect(image, portrait, .{ .color = tint });
        if (enemy) |monster| {
            const badge = style.badge;
            badge.draw(origin);
            const center = badge.rect(origin).center();
            style.number.drawFmt("{d}", .{monster.number}, center);
        }
        pos = pos.addX(style.step);
    }
}
