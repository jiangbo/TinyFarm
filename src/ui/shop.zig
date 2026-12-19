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
    empty: widget.Label,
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
    var count: usize = Inventory.capacity;
    for (std.enums.values(config.ShopId)) |id| {
        count = @max(count, config.shop(id).entries.len);
    }
    break :blk count;
};

const sellHint: zhu.text.Ref = .{
    .text = "上下选择物品，确认出售一个，取消返回。",
};
const layout: ShopView = @import("shop.zon");
var view: ShopView = undefined;
var origin: zhu.Vector2 = undefined;
var current: config.Shop = undefined;
var rows: [maxRows]widget.Button = undefined;
var offers: [Inventory.capacity]config.ShopEntry = undefined;

fn selling() bool {
    return view.mode.selected == 1;
}

fn entries() []const config.ShopEntry {
    return if (selling()) offers[0..view.list.items.len] else current.entries;
}

pub fn open(id: config.ShopId) void {
    current = config.shop(id);
    view = layout;
    origin = zhu.camera.place(view.panel.size, .center);
    showGoods();
}

fn showGoods() void {
    std.debug.assert(current.entries.len > 0);
    for (current.entries, 0..) |entry, i| setRow(i, entry.item, i);
    setList(current.entries.len);
    view.hint = layout.hint;
}

fn showInventory(inv: *const Inventory, selected: usize) void {
    var count: usize = 0;
    for (&inv.bag.store.stacks, 0..) |slot, index| {
        const stack = slot orelse continue;
        const price = config.sellPrice(stack.item) orelse continue;
        offers[count] = .{ .item = stack.item, .price = price };
        // 跳过空槽和不可出售的物品后，行号与槽位不再对应。
        setRow(count, stack.item, index);
        count += 1;
    }
    setList(count);
    if (count > 0) {
        view.list.selected = @min(selected, count - 1);
        revealSelection();
    }
    view.hint.text = sellHint;
}

fn setRow(i: usize, item: config.ItemId, index: usize) void {
    const button = &rows[i];
    button.* = view.row.button;
    button.event = @intCast(index);
    button.label = .{ .name = config.item(item).name };
    const y = @as(f32, @floatFromInt(i)) * view.row.step;
    button.shape.move(.xy(0, y));
}

fn setList(count: usize) void {
    view.list.items = rows[0..count];
    view.list.reset();
    view.scroll = layout.scroll;
    view.scroll.content = @as(f32, @floatFromInt(count)) * view.row.step;
    view.actions.disabled = if (count == 0) &.{ 0, 1, 2 } else layout.actions.disabled;
    view.actions.reset();
}

pub fn update(world: *ecs.World) bool {
    if (zhu.action.released(.cancel)) return true;
    const inv = world.getResourcePtr(Inventory).?;
    const previous = view.mode.selected;
    _ = view.mode.update(origin, .{ .nav = .{
        .left = zhu.action.pressed(.left),
        .right = zhu.action.pressed(.right),
    } });
    if (previous != view.mode.selected) {
        if (selling()) showInventory(inv, 0) else showGoods();
        return false;
    }
    if (!selling()) _ = view.category.update(origin, .{});
    updateList();

    // 交互按下推进对白，松开时不能同时确认交易。
    const enter = zhu.key.anyPressed(&.{ .ENTER, .SPACE });
    const confirm = enter or zhu.action.pressed(.interact);
    const nav: widget.ButtonGroup.Nav = .{
        .confirm = confirm and view.list.selected != null,
    };
    const action = view.actions.update(origin, .{ .nav = nav }) orelse return false;
    switch (action) {
        0 => return true,
        3 => if (selling()) sellOne(inv) else buyOne(inv),
        else => unreachable,
    }
    return false;
}

fn buyOne(inv: *Inventory) void {
    const entry = current.entries[view.list.selected.?];
    inv.buy(entry) catch |err| {
        const message = switch (err) {
            error.NotEnoughGold => "金币不足。",
            error.BagFull => "背包已满。",
        };
        view.hint.text = .{ .text = message };
        return;
    };
    view.hint.text = .{ .text = "购买成功！" };
}

fn sellOne(inv: *Inventory) void {
    const i = view.list.selected.?;
    const slot = rows[i].event;
    inv.sell(slot, offers[i].item) catch |err| {
        showInventory(inv, i);
        const message = switch (err) {
            error.NotForSale => "此物品不可出售。",
            error.MissingItem => "物品不足。",
            error.GoldOverflow => "金币已达上限。",
        };
        view.hint.text = .{ .text = message };
        return;
    };
    if (inv.bag.get(slot) == null) showInventory(inv, i);
    view.hint.text = .{ .text = "出售成功！" };
}

fn updateList() void {
    const scroll = &view.scroll;
    const list = &view.list;
    const nav: widget.ButtonGroup.Nav = .{
        .up = zhu.action.pressed(.up),
        .down = zhu.action.pressed(.down),
    };

    const previous = list.selected;
    _ = scroll.update(origin);
    _ = list.update(scroll.contentOrigin(origin), .{
        .press = scroll.press(),
        .nav = nav,
        .clip = scroll.rect.offset(origin),
    });
    if (previous != list.selected) {
        view.hint.text = if (selling()) sellHint else layout.hint.text;
    }
    if (nav.up != nav.down) revealSelection();
}

fn revealSelection() void {
    const i = view.list.selected orelse return;
    const scroll = &view.scroll;
    const row = rows[i].shape.toRect();
    const bottom = row.min.y + row.size.y;
    const min = bottom - scroll.rect.size.y;
    scroll.offset = std.math.clamp(scroll.offset, min, row.min.y);
}

pub fn draw(world: *const ecs.World) void {
    zhu.batch.drawShape(zhu.camera.windowRect(), .{ .color = view.overlay });
    view.panel.draw(origin);
    view.title.drawText(current.title, origin);
    const inv = world.getResourcePtr(Inventory).?;
    view.balance.drawFmt("金币：{d}", .{inv.gold}, origin);
    view.greeting.drawText(current.greeting, origin);

    drawTabs(&view.mode);
    if (selling()) {
        const backpack = zhu.i18n.get(.@"inventory.menu.backpack");
        view.category.drawLabel(origin, 0, backpack);
    } else drawTabs(&view.category);
    drawList();
    view.scroll.drawBar(origin);

    if (view.list.selected) |i| {
        drawDetail(inv, entries()[i], rows[i].event);
    } else {
        view.empty.draw(origin);
    }
    view.actions.draw(origin);
    const mode = view.mode.items[view.mode.selected.?];
    view.actions.drawLabel(origin, 2, mode.label.toText());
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
    for (entries(), list.items) |entry, button| {
        const pos = button.shape.toRect().min.add(start);
        const icon = zhu.image(config.item(entry.item).icon);
        zhu.batch.drawImage(icon, pos.add(view.row.icon), .{});
    }
    list.drawText(start);
    for (entries(), list.items) |entry, button| {
        const pos = start.add(button.shape.toRect().min);
        view.row.price.drawFmt(layout.moneyFormat, .{entry.price}, pos);
    }
}

fn drawDetail(inv: *const Inventory, entry: config.ShopEntry, index: usize) void {
    const detail = &view.detail;
    const pos = origin.add(detail.position);
    const id = entry.item;
    const item = config.item(id);
    detail.name.drawI18n(item.name, pos);
    detail.description.drawI18n(item.description, pos);
    detail.divider.draw(pos);
    for (detail.captions) |caption| caption.draw(pos);
    detail.price.drawFmt(layout.moneyFormat, .{entry.price}, pos);
    detail.total.drawFmt(layout.moneyFormat, .{entry.price}, pos);
    detail.quantity.draw(pos);

    const bag = &inv.bag;
    const owned = if (selling()) bag.get(index).?.count else bag.count(id);
    detail.owned.drawFmt("{d}", .{owned}, pos);

    var balance = inv.gold;
    if (selling()) {
        balance = inv.previewSell(index, id) catch return detail.balance.draw(pos);
    } else {
        if (balance < entry.price) return detail.balance.draw(pos);
        balance -= entry.price;
    }
    detail.balance.drawFmt(layout.moneyFormat, .{balance}, pos);
}
