const zhu = @import("zhu");
const ecs = @import("ecs");

const Notice = @import("../resource/Notice.zig");

const World = ecs.World;

const panel = zhu.NineImage.init(zhu.image(.@"ui/dialog"), .{
    .min = .xy(3, 4),
    .max = .xy(3, 3),
});

pub fn update(world: *const World, delta: f32) void {
    const data = world.getResourcePtr(Notice).?;
    if (data.timer <= 0) return;
    data.timer -= delta;
    if (data.timer <= 0) data.reset();
}

pub fn draw(world: *const World) void {
    const data = world.getResourcePtr(Notice).?;
    if (data.timer <= 0) return;

    const text = data.text();
    const option = zhu.text.Option{ .color = .black, .max = 240 };
    const textSize = zhu.text.measure(text, option);
    const size = textSize.add(.xy(18, 14)).max(.xy(176, 40));
    const pos = zhu.Vector2.xy((zhu.camera.size().x - size.x) * 0.5, 12);
    const rect: zhu.Rect = .init(pos, size);

    zhu.batch.drawNine(panel, rect, .{});
    zhu.text.draw(text, rect.min.add(.xy(9, 7)), option);
}
