const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("component.zig");

const widget = zhu.extend.widget;
const Encounter = component.map.Encounter;

// 临时返回按钮，正式战斗界面接入后移除。
var back: widget.Click = .{};

fn backRect() zhu.Rect {
    const size = zhu.Vector2.xy(112, 32);
    const origin = zhu.camera.place(size, .xy(0.5, 1));
    return .init(origin.addXY(0, -16), size);
}

var ground: zhu.Image = undefined;
var backdrop: zhu.Image = undefined;
var monster: component.actor.Actor = undefined;
var monsterCount: usize = undefined;
var offset: zhu.Vector2 = undefined;
var animator: zhu.FrameAnimator = undefined;

pub fn init() void {
    ground = zhu.assets.loadImage(.battleGround, .{});
    backdrop = zhu.assets.loadImage(.battleBackdrop, .{});
}

pub fn enter(world: *const ecs.World, enemy: ecs.Entity) void {
    monsterCount = world.get(enemy, Encounter).troop.count();
    monster = world.get(enemy, component.actor.Actor);
    monster.action = .idle;
    monster.facing = .right;
    offset = world.get(enemy, component.render.Sprite).offset;
    animator = monster.animation().frameAnimator();
}

pub fn update(world: *ecs.World, delta: f32) bool {
    _ = animator.update(delta);
    const nav = widget.Nav.read(.press);
    if (!back.update(backRect(), .release) and !nav.confirm and !nav.cancel) {
        return false;
    }

    const enemy = world.takeCurrent(Encounter).?;
    const encounter = world.getPtr(enemy, Encounter);
    encounter.cooldown = 1;
    const wander = world.getPtr(enemy, component.actor.Wander);
    world.getPtr(enemy, component.Position).* = wander.home;
    world.getPtr(enemy, component.motion.Velocity).value = .zero;
    world.getPtr(enemy, component.actor.Actor).action = .idle;
    wander.target = wander.home;
    wander.moving = false;
    wander.waitTimer = encounter.cooldown;
    wander.stuckTimer = 0;
    return true;
}

pub fn draw() void {
    drawLayer(ground, 1);
    drawLayer(backdrop, 0.4);

    drawMonsters();

    const rect = backRect();
    const color: zhu.Color = if (back.pressed()) .rgb(25, 38, 44) else .rgb(42, 64, 70);
    zhu.batch.drawShape(rect, .{ .color = color, .border = .{ .width = 1 } });
    zhu.text.drawI18n(.@"common.back", rect.center(), .{ .anchor = .center });
}

fn drawMonsters() void {
    const center = zhu.Vector2.xy(160, 172);
    const step = zhu.Vector2.xy(-18, 30);
    const middle = @as(f32, @floatFromInt(monsterCount - 1)) * 0.5;
    const scale = 2;
    const image = animator.imageRow(monster.frameRow());
    for (0..monsterCount) |i| {
        const index: f32 = @floatFromInt(i);
        var position = center.add(step.scale(index - middle));
        position.y = std.math.clamp(position.y, 96, 226);
        zhu.batch.drawImage(image, position.add(offset.scale(scale)), .{
            .size = image.size.scale(scale),
            .flip = .{ .x = monster.flip() },
        });
    }
}

fn drawLayer(image: zhu.Image, vertical: f32) void {
    const screen = zhu.camera.size();
    const ratio = image.size.div(screen);
    const crop = screen.scale(@min(ratio.x, ratio.y));
    const source = image.rect().place(crop, .xy(0.5, vertical));
    zhu.batch.drawImage(image.sub(source), .zero, .{ .size = screen });
}
