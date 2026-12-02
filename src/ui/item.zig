const zhu = @import("zhu");

const component = @import("../component.zig");
const factory = @import("../factory.zig");

const ItemEnum = component.item.ItemEnum;
const NineSource = zhu.NineImage.Source;

pub const Tooltip = struct {
    imageId: zhu.graphics.ImageId,
    minSize: zhu.Vector2,
    offset: zhu.Vector2,
    padding: zhu.Vector2,
    spacing: f32,
    text: zhu.text.Option,
    panel: NineSource,
};

const tooltip: Tooltip = @import("tooltip.zon");

pub const TooltipAnchor = union(enum) { mouse, above: zhu.Vector2, beside: zhu.Rect };

pub fn drawTooltip(itemType: ItemEnum, anchor: TooltipAnchor) void {
    const item = factory.itemConfig(itemType);

    const option = tooltip.text;
    const categoryColor = zhu.Color.gray(51, 255).toSrgb();
    const categoryOption = option.with(.color, categoryColor);
    const lines = [_]zhu.text.Line{
        .{ .text = item.name, .option = option },
        .{ .text = item.category, .option = categoryOption },
        .{ .text = item.description, .option = option },
    };

    const textSize = zhu.text.measureLines(&lines, tooltip.spacing);
    const size = textSize.add(tooltip.padding.scale(2)).max(tooltip.minSize);

    const popup: zhu.widget.Popup = switch (anchor) {
        .mouse => .{
            .anchor = zhu.mouse.pos,
            .size = size,
            // 鼠标定位按最大宽度判方向，避免详情框左右跳。
            .maxSize = .{ .x = 200, .y = size.y },
            .offset = tooltip.offset,
        },
        .above => |point| .{
            .anchor = point,
            .size = size,
            .offset = .xy(-size.x * 0.5, -size.y - 6),
        },
        .beside => |rect| blk: {
            const left = rect.center().x > zhu.camera.size.x * 0.5;
            const edge = if (left) rect.min.x else rect.max().x;
            const offset = if (left) -size.x - 6 else 6;
            break :blk .{
                .anchor = .xy(edge, rect.min.y),
                .size = size,
                .offset = .xy(offset, 0),
            };
        },
    };
    const position = zhu.widget.popupPosition(popup);

    const image = zhu.assets.getImage(tooltip.imageId).?;
    const panel = zhu.NineImage.from(image, tooltip.panel);
    zhu.batch.drawNine(panel, .init(position, size));

    const pos = position.add(tooltip.padding);
    zhu.text.drawLines(&lines, pos, tooltip.spacing);
}

pub fn drawIcon(itemType: ItemEnum, position: zhu.Vector2) void {
    const icon = factory.itemConfig(itemType).icon;
    zhu.batch.drawImage(factory.resolveImage(icon), position, .{
        .size = icon.size,
        .anchor = .center,
    });
}

pub fn drawCount(count: u32, rect: zhu.Rect) void {
    const pos = rect.max().sub(.all(1));
    zhu.text.drawFmt("{d}", .{count}, pos, .{ .anchor = .one });
}
