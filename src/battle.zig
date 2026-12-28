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

pub fn init() void {
    ground = zhu.assets.loadImage(.battleGround, .{});
    backdrop = zhu.assets.loadImage(.battleBackdrop, .{});
}

pub fn update(world: *ecs.World) bool {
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

    const rect = backRect();
    const color: zhu.Color = if (back.pressed()) .rgb(25, 38, 44) else .rgb(42, 64, 70);
    zhu.batch.drawShape(rect, .{ .color = color, .border = .{ .width = 1 } });
    zhu.text.drawI18n(.@"common.back", rect.center(), .{ .anchor = .center });
}

fn drawLayer(image: zhu.Image, vertical: f32) void {
    const screen = zhu.camera.size();
    const ratio = image.size.div(screen);
    const crop = screen.scale(@min(ratio.x, ratio.y));
    const source = image.rect().place(crop, .xy(0.5, vertical));
    zhu.batch.drawImage(image.sub(source), .zero, .{ .size = screen });
}
