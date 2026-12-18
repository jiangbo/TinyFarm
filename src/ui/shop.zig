const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const config = @import("../config.zig");
const Inventory = @import("../resource/Inventory.zig");

const widget = zhu.extend.widget;

const ShopView = struct {
    overlay: zhu.Color,
    panel: widget.Panel,
    title: widget.Label,
    balance: widget.Label,
    greeting: widget.Label,
    mode: widget.ButtonGroup,
    category: widget.ButtonGroup,
    tabLine: widget.Panel,
    tabMark: widget.Panel,
    scroll: widget.Scroll,
    list: widget.ButtonGroup,
    row: struct {
        button: widget.Button,
        step: f32,
        icon: zhu.Vector2,
        price: widget.Label,
    },
    moneyFormat: []const u8,
    detail: struct {
        position: zhu.Vector2,
        name: widget.Label,
        description: widget.Label,
        divider: widget.Panel,
        captions: []const widget.Label,
        price: widget.Label,
        owned: widget.Label,
        total: widget.Label,
        balance: widget.Label,
        quantity: widget.Label,
    },
    actions: widget.ButtonGroup,
    footer: widget.Panel,
    hint: widget.Label,
};

const maxRows = blk: {
    var count: usize = 0;
    for (std.enums.values(config.ShopId)) |id| {
        count = @max(count, config.shop(id).entries.len);
    }
    break :blk count;
};

const layout: ShopView = @import("shop.zon");
var view: ShopView = undefined;
var origin: zhu.Vector2 = undefined;
var current: config.Shop = undefined;
var rows: [maxRows]widget.Button = undefined;

pub fn open(id: config.ShopId) void {
    current = config.shop(id);
    view = layout;
    origin = zhu.camera.place(view.panel.size, .center);
    view.actions.reset();

    const count = current.entries.len;
    std.debug.assert(count > 0);
    var y: f32 = 0;
    for (rows[0..count], current.entries, 0..) |*button, entry, i| {
        button.* = view.row.button;
        button.event = @intCast(i);
        button.label = config.item(entry.item).name;
        button.shape.move(.xy(0, y));
        y += view.row.step;
    }
    view.list.items = rows[0..count];
    view.scroll.content = y;
}

pub fn update() bool {
    if (zhu.action.released(.cancel)) return true;
    _ = view.mode.update(origin, .{});
    _ = view.category.update(origin, .{});
    updateList();

    // 交互按下推进对白，松开时不能同时确认关闭商店。
    const enter = zhu.key.anyPressed(&.{ .ENTER, .SPACE });
    const confirm = enter or zhu.action.pressed(.interact);
    return view.actions.update(origin, .{ .nav = .{ .confirm = confirm } }) != null;
}

fn updateList() void {
    const scroll = &view.scroll;
    const list = &view.list;
    const nav: widget.ButtonGroup.Nav = .{
        .up = zhu.action.pressed(.up),
        .down = zhu.action.pressed(.down),
    };

    const moved = scroll.update(origin);
    // 鼠标松开也会标记为移动，不能在拖动结束时悬停选中。
    const hovering = !scroll.drag.active() and !zhu.touch.anyReleased();
    _ = list.update(scroll.contentOrigin(origin), .{
        .press = scroll.press(),
        .nav = nav,
        .clip = scroll.rect.offset(origin),
        .selectOnHover = hovering and !moved,
    });
    if (nav.up == nav.down) return;
    const row = list.items[list.selected.?].shape.toRect();
    const bottom = row.min.y + row.size.y;
    const min = bottom - scroll.rect.size.y;
    scroll.offset = std.math.clamp(scroll.offset, min, row.min.y);
}

pub fn draw(world: *const ecs.World) void {
    zhu.batch.drawShape(zhu.camera.windowRect(), .{ .color = view.overlay });
    view.panel.draw(origin);
    view.title.drawText(origin, current.title);
    view.balance.draw(origin);
    view.greeting.drawText(origin, current.greeting);

    drawTabs(&view.mode);
    drawTabs(&view.category);
    drawList();
    view.scroll.drawBar(origin);

    const entry = current.entries[view.list.selected.?];
    const inv = world.getResourcePtr(Inventory).?;
    drawDetail(entry, inv.bag.count(entry.item));
    view.actions.draw(origin);
    view.footer.draw(origin);
    view.hint.draw(origin);
}

fn drawTabs(group: *const widget.ButtonGroup) void {
    group.draw(origin);
    const first = group.items[0].shape.toRect();
    view.tabLine.draw(origin.add(first.min));
    const rect = group.items[group.selected.?].shape.toRect();
    view.tabMark.draw(origin.add(rect.min));
}

fn drawList() void {
    const clip = view.scroll.begin(origin) orelse return;
    defer clip.end();
    const start = view.scroll.contentOrigin(origin);
    const list = &view.list;
    list.drawImage(start);
    for (current.entries, list.items) |entry, button| {
        const pos = button.shape.toRect().min.add(start);
        const icon = zhu.image(config.item(entry.item).icon);
        zhu.batch.drawImage(icon, pos.add(view.row.icon), .{});
    }
    list.drawText(start);
    for (current.entries, list.items, 0..) |entry, button, i| {
        const state = list.buttonState(i);
        var price = view.row.price;
        if (state == .selected or state == .pressed) {
            price.option.color = button.style(state).text.color;
        }
        const pos = start.add(button.shape.toRect().min);
        price.drawFmt(pos, layout.moneyFormat, .{entry.price});
    }
}

fn drawDetail(entry: config.ShopEntry, owned: u64) void {
    const detail = &view.detail;
    const pos = origin.add(detail.position);
    const item = config.item(entry.item);
    detail.name.drawText(pos, item.name);
    detail.description.drawText(pos, item.description);
    detail.divider.draw(pos);
    for (detail.captions) |caption| caption.draw(pos);
    detail.price.drawFmt(pos, layout.moneyFormat, .{entry.price});
    detail.owned.drawFmt(pos, "{d}", .{owned});
    detail.total.drawFmt(pos, layout.moneyFormat, .{entry.price});
    detail.balance.draw(pos);
    detail.quantity.draw(pos);
}
