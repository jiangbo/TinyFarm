const zhu = @import("zhu");

const config = @import("../config.zig");

const widget = zhu.extend.widget;

pub const Tooltip = struct {
    image: zhu.Image.Name,
    minSize: zhu.Vector2,
    offset: zhu.Vector2,
    padding: zhu.Vector2,
    spacing: f32,
    text: zhu.text.Option,
    patch: zhu.NineImage.Patch,
};

const tooltip: Tooltip = @import("tooltip.zon");
const panel = zhu.NineImage.init(zhu.image(tooltip.image), tooltip.patch);

pub const TooltipAnchor = union(enum) { mouse, above: zhu.Vector2, beside: zhu.Rect };

pub fn drawTooltip(itemId: config.Item.Id, anchor: TooltipAnchor) void {
    const item = config.Item.get(itemId);

    var option = tooltip.text;
    if (anchor == .beside) {
        const rect = anchor.beside;
        const space = @max(rect.min.x, zhu.camera.size().x - rect.max().x);
        const width = @max(tooltip.minSize.x, space - 12);
        option.max = @min(option.max, width - tooltip.padding.x * 2);
    }
    const categoryColor = zhu.Color.gray(51, 255).toSrgb();
    const categoryOption = option.with(.color, categoryColor);
    const lines = [_]zhu.text.Line{
        .{ .text = zhu.i18n.get(item.name), .option = option },
        .{ .text = zhu.i18n.get(item.category), .option = categoryOption },
        .{ .text = zhu.i18n.get(item.description), .option = option },
    };

    const textSize = zhu.text.measureLines(&lines, tooltip.spacing);
    const size = textSize.add(tooltip.padding.scale(2)).max(tooltip.minSize);

    const popup: widget.Popup = switch (anchor) {
        .mouse => .{
            .anchor = zhu.mouse.pos,
            .size = size,
            // 鼠标定位按最大宽度判方向，避免详情框左右跳。
            .maxSize = .xy(option.max + tooltip.padding.x * 2, size.y),
            .offset = tooltip.offset,
        },
        .above => |point| .{
            .anchor = point,
            .size = size,
            .offset = .xy(-size.x * 0.5, -size.y - 6),
        },
        .beside => |rect| blk: {
            const left = rect.center().x > zhu.camera.size().x * 0.5;
            const edge = if (left) rect.min.x else rect.max().x;
            const offset = if (left) -size.x - 6 else 6;
            break :blk .{
                .anchor = .xy(edge, rect.min.y),
                .size = size,
                .offset = .xy(offset, 0),
            };
        },
    };
    const position = widget.popupPosition(popup);

    zhu.batch.drawNine(panel, .init(position, size), .{});

    const pos = position.add(tooltip.padding);
    zhu.text.drawLines(&lines, pos, tooltip.spacing);
}
