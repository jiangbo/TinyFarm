const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const Notice = @import("../resource.zig").Notice;

const World = ecs.World;
const option = zhu.text.Option{ .color = .black, .max = 144 };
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
    var normal = bubbleRect(world, notice.normal(), 4);
    var item = bubbleRect(world, notice.item(), 56);

    if (normal != null and item != null) {
        separateBubbles(&normal.?, &item.?);
    }
    if (normal) |rect| drawBubble(rect, notice.normal().text());
    if (item) |rect| drawBubble(rect, notice.item().text());
}

// 多行提示重叠时优先上移物品气泡，屏幕上方空间不足时再下移普通气泡。
fn separateBubbles(normal: *zhu.Rect, item: *zhu.Rect) void {
    if (normal.overlapArea(item.*) == null) return;
    item.min.y = @max(0, normal.min.y - item.size.y - 4);
    normal.min.y = item.max().y + 4;
}

fn bubbleTarget(world: *const World, message: *const Notice.Message) ?ecs.Entity {
    if (message.target) |handle| return world.entities.get(handle);
    return world.current(component.actor.Player);
}

fn bubbleRect(world: *const World, message: *const Notice.Message, gap: f32) ?zhu.Rect {
    if (message.timer <= 0) return null;
    const entity = bubbleTarget(world, message) orelse return null;
    const position = world.get(entity, component.Position);
    const sprite = world.get(entity, ?component.render.Sprite);
    const offset = if (sprite) |s| s.offset.y else -16;
    const head = zhu.camera.main.toWindow(position.addY(offset));

    const textSize = zhu.text.measure(message.text(), option);
    const size = textSize.add(.all(16)).max(.xy(160, 48));
    const preferred = head.addXY(-size.x / 2, -gap - size.y);
    const limit = zhu.camera.size().sub(size).max(.zero);
    return .init(preferred.clamp(.zero, limit).round(), size);
}

fn drawBubble(rect: zhu.Rect, text: []const u8) void {
    zhu.batch.drawNine(panel, rect, .{});
    zhu.text.draw(text, rect.min.addXY(8, 8), option);
}
