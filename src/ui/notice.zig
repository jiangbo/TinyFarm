const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const resource = @import("../resource.zig");
const Notice = resource.Notice;

const World = ecs.World;
const panel = zhu.NineImage.init(zhu.image(.@"ui/dialog"), .{
    .min = .xy(3, 4),
    .max = .xy(3, 3),
});

pub fn update(world: *const World, delta: f32) void {
    const notice = world.getResource(Notice);
    notice.normal().update(delta);
    notice.item().update(delta);
}

pub fn draw(world: *const World) void {
    const notice = world.getResource(Notice);
    if (notice.normal().timer > 0) drawBubble(world, notice.normal());
    if (notice.item().timer > 0) drawItem(notice.item().text());
}

fn drawItem(text: []const u8) void {
    const option = zhu.text.Option{ .color = .black, .max = 240 };
    const size = zhu.text.measure(text, option).add(.xy(18, 14)).max(.xy(176, 40));
    const pos = zhu.camera.place(size, .xy(0.5, 0)).addY(12).round();
    zhu.batch.drawNine(panel, .init(pos, size), .{});
    zhu.text.draw(text, pos.addXY(9, 7), option);
}

fn bubbleTarget(world: *const World, message: *const Notice.Message) ?ecs.Entity {
    if (message.target) |handle| return world.entities.get(handle);
    return world.current(component.actor.Player);
}

fn speakerName(world: *const World, entity: ecs.Entity) []const u8 {
    if (entity == world.current(component.actor.Player)) {
        const avatar = world.getResource(resource.Avatar);
        const name = std.mem.sliceTo(&avatar.name, 0);
        if (name.len != 0) return name;
        return zhu.i18n.get(.@"actor.player.name");
    }
    const npc = world.get(entity, ?component.actor.Npc) orelse return "";
    return zhu.i18n.get(npc.name orelse return "");
}

fn drawBubble(world: *const World, message: *const Notice.Message) void {
    const entity = bubbleTarget(world, message) orelse return;
    const position = world.get(entity, component.Position);
    const sprite = world.get(entity, ?component.render.Sprite);
    const offset = if (sprite) |s| s.offset.y else -16;
    const head = zhu.camera.main.toWindow(position.addY(offset));

    const name = speakerName(world, entity);
    var buffer: [1280]u8 = undefined;
    var text = message.text();
    if (name.len != 0) text = zhu.format(&buffer, "{s}:\n{s}", .{ name, text });
    const option = zhu.text.Option{ .color = .black, .max = 144 };
    const textSize = zhu.text.measure(text, option);
    const size = textSize.add(.all(16)).max(.xy(160, 48));
    const preferred = head.addXY(-size.x / 2, -4 - size.y);
    const limit = zhu.camera.size().sub(size).max(.zero);
    const rect = zhu.Rect.init(preferred.clamp(.zero, limit).round(), size);
    zhu.batch.drawNine(panel, rect, .{});
    zhu.text.draw(text, rect.min.addXY(8, 8), option);
}
