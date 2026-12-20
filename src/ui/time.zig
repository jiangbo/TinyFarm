const zhu = @import("zhu");
const ecs = @import("ecs");

const Clock = @import("../resource/Clock.zig");
const Settings = @import("../resource/Settings.zig");

const World = ecs.World;

const clockRect = zhu.Rect.init(.xy(10, 10), .all(64));
const panelRect = zhu.Rect.init(clockRect.min.addXY(40, 4), .xy(118, 56));
const dayRect = zhu.Rect.init(panelRect.min.addXY(28, 6), .xy(66, 20));
const timeRect = dayRect.offset(.xy(0, dayRect.size.y + 4));

const clockSheet = zhu.image(.@"farm-rpg/UI/Clock/Clock.png");
const clockFace = clockSheet.sub(.init(.zero, .all(32)));
const clockHand = zhu.image(.@"farm-rpg/UI/Clock/clock hand.png");
const panelImage = zhu.NineImage.init(zhu.image(.@"ui/clock/panel"), .{
    .min = .xy(1, 3),
    .max = .xy(1, 1),
});
const labelImage = zhu.NineImage.init(zhu.image(.@"ui/clock/label"), .{
    .min = .xy(1, 1),
    .max = .xy(1, 1),
});

var click: zhu.extend.widget.Click = .{};

pub fn update(world: *World) void {
    // 已捕获鼠标的 HUD 控件优先。悬停或按住钟面时拦截地图工具输入。
    const clicked = click.update(clockRect, .release);
    const overClock = zhu.mouse.takeHover(clockRect) or click.pressed();
    if (overClock) zhu.mouse.block();

    if (clicked or zhu.action.pressed(.light)) {
        const settings = world.getResource(Settings);
        settings.lightOn = !settings.lightOn;
    }
}

pub fn draw(world: *const World) void {
    const clock = world.getResource(Clock);

    zhu.batch.drawNine(panelImage, panelRect, .{});
    zhu.batch.drawImageRect(clockFace, clockRect, .{});

    const index: u8 = ((clock.hour + 13) % 24) / 3;
    const handX = @as(f32, @floatFromInt(index)) * clockFace.size.x;
    const image = clockHand.sub(.init(.xy(handX, 0), clockFace.size));
    zhu.batch.drawImageRect(image, clockRect, .{});

    zhu.batch.drawNine(labelImage, dayRect, .{});
    zhu.batch.drawNine(labelImage, timeRect, .{});

    const option: zhu.text.Option = .{
        .shadow = .{ .color = .{ .a = 136 } },
        .anchor = .center,
    };
    zhu.text.drawI18nFmt(.@"hud.day", .{ .day = clock.day }, dayRect.center(), option);

    var buffer: [16]u8 = undefined;
    const args = .{ clock.hour, @as(u8, @intFromFloat(clock.minute)) };
    const timeText = zhu.format(&buffer, "{d:0>2}:{d:0>2}", args);
    zhu.text.draw(timeText, timeRect.center(), option);
}
