const zhu = @import("zhu");
const ecs = @import("ecs");

const Clock = @import("../resource/Clock.zig");
const Settings = @import("../resource/Settings.zig");

const World = ecs.World;

const uiScale: f32 = 2.0;
const clockCamera = zhu.Camera.windowScale(.xy(10, 10), .all(uiScale));
// 钟面和指针共用的绘制起点，使用时钟的局部坐标。
const clockOrigin = zhu.Vector2.xy(0, -2);
const clockSize = zhu.Vector2.xy(32, 32);

var click: zhu.widget.Click = .{};
var extras: zhu.Image = undefined;
var clockFace: zhu.Image = undefined;
var clockHand: zhu.Image = undefined;
var panelImage: zhu.NineImage = undefined;
var labelImage: zhu.NineImage = undefined;

pub fn init() void {
    extras = zhu.getImage("farm-rpg/UI/Clock/Extras.png").?;
    clockFace = zhu.getImage("farm-rpg/UI/Clock/Clock.png").?
        .sub(.init(.zero, clockSize));
    clockHand = zhu.getImage("farm-rpg/UI/Clock/clock hand.png").?;

    var image = extras.sub(.init(.xy(66, 65), .xy(59, 28)));
    panelImage = .{
        .image = image,
        .patch = .{ .min = .xy(1, 3), .max = .xy(1, 1) },
    };

    image = extras.sub(.init(.xy(71, 99), .xy(33, 10)));
    labelImage = .{
        .image = image,
        .patch = .{ .min = .xy(1, 1), .max = .xy(1, 1) },
    };
}

pub fn update(world: *World) void {
    // 绘制时使用缩放相机，点击区域要换算到窗口逻辑坐标。
    const origin = clockCamera.toWindow(clockOrigin);
    const area = zhu.Rect.init(origin, clockSize.scale(uiScale));

    // 已捕获鼠标的 HUD 控件优先。悬停或按住钟面时拦截地图工具输入。
    const overClock = zhu.mouse.hover(area) or click.pressed();
    const clicked = !zhu.mouse.captured and click.update(area, .release);
    zhu.mouse.captured = zhu.mouse.captured or overClock;

    if (clicked or zhu.action.pressed(.light)) {
        const settings = world.getResourcePtr(Settings).?;
        settings.lightOn = !settings.lightOn;
    }
}

pub fn draw(world: *const World) void {
    const clock = world.getResourcePtr(Clock).?;

    const previous = zhu.batch.swapCamera(clockCamera);
    defer _ = zhu.batch.swapCamera(previous);

    zhu.batch.drawNine(panelImage, panelImage.rectAt(.xy(20, 0)), .{});
    zhu.batch.drawImage(clockFace, clockOrigin, .{});

    const index: u8 = ((clock.hour + 13) % 24) / 3;
    const handX = @as(f32, @floatFromInt(index)) * clockSize.x;
    const image = clockHand.sub(.init(.xy(handX, 0), clockSize));
    zhu.batch.drawImage(image, clockOrigin, .{});

    const size = labelImage.image.size;
    const rect = zhu.Rect.init(.xy(34, 3), size);
    const timeRect = rect.offset(.xy(0, size.y + 2));
    zhu.batch.drawNine(labelImage, rect, .{});
    zhu.batch.drawNine(labelImage, timeRect, .{});

    var buffer: [16]u8 = undefined;
    var option: zhu.text.Option = .{
        .scale = .all(1.0 / uiScale),
        .anchor = .center,
    };
    const dayText = zhu.format(&buffer, "Day {d}", .{clock.day});
    zhu.text.draw(dayText, rect.center(), option);

    const args = .{ clock.hour, @as(u8, @intFromFloat(clock.minute)) };
    const timeText = zhu.format(&buffer, "{d:0>2}:{d:0>2}", args);
    option.offset = .xy(0, 1 / uiScale);
    zhu.text.draw(timeText, timeRect.center(), option);
}
