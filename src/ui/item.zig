const zhu = @import("zhu");

const config = @import("../config.zig");

const widget = zhu.extend.widget;

const tooltip: widget.Tooltip = @import("tooltip.zon");

pub fn drawTooltip(itemId: config.Item.Id) void {
    const item = config.Item.get(itemId);
    const option = tooltip.option;
    const categoryColor = zhu.Color.gray(51, 255).toSrgb();
    const categoryOption = option.with(.color, categoryColor);
    const lines = [_]zhu.text.Line{
        .{ .text = zhu.i18n.get(item.name), .option = option },
        .{ .text = zhu.i18n.get(item.category), .option = categoryOption },
        .{ .text = zhu.i18n.get(item.description), .option = option },
    };

    tooltip.drawLines(&lines, zhu.mouse.pos);
}
