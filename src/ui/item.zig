const zhu = @import("zhu");

const config = @import("../config.zig");

const widget = zhu.extend.widget;

pub const Tooltip = struct {
    image: zhu.Image.Name,
    minSize: zhu.Vector2,
    offset: zhu.Vector2,
    padding: zhu.Vector2,
    lines: zhu.text.LinesOption,
    text: zhu.text.Option,
    patch: zhu.NineImage.Patch,
};

const tooltip: Tooltip = @import("tooltip.zon");
const panel = zhu.NineImage.init(zhu.image(tooltip.image), tooltip.patch);

pub fn drawTooltip(itemId: config.Item.Id) void {
    const item = config.Item.get(itemId);
    const option = tooltip.text;
    const categoryColor = zhu.Color.gray(51, 255).toSrgb();
    const categoryOption = option.with(.color, categoryColor);
    const lines = [_]zhu.text.Line{
        .{ .text = zhu.i18n.get(item.name), .option = option },
        .{ .text = zhu.i18n.get(item.category), .option = categoryOption },
        .{ .text = zhu.i18n.get(item.description), .option = option },
    };

    const textSize = zhu.text.measureLines(&lines, tooltip.lines);
    const size = textSize.add(tooltip.padding.scale(2)).max(tooltip.minSize);

    // 按最大宽度判方向，避免提示框左右跳。
    const maxSize = zhu.Vector2.xy(tooltip.lines.max + tooltip.padding.x * 2, size.y);
    const position = drawTooltipPanel(size, maxSize);
    zhu.text.drawLines(&lines, position.add(tooltip.padding), tooltip.lines);
}

pub fn drawTooltipPanel(size: zhu.Vector2, maxSize: ?zhu.Vector2) zhu.Vector2 {
    const position = widget.popupPosition(.{
        .anchor = zhu.mouse.pos,
        .size = size,
        .maxSize = maxSize,
        .offset = tooltip.offset,
    });
    zhu.batch.drawNine(panel, .init(position, size), .{});
    return position;
}
