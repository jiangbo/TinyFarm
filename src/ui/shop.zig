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
    for (std.enums.values(config.Shop.Id)) |id| {
        count = @max(count, config.Shop.get(id).entries.len);
    }
    break :blk count;
};

const sellHint: zhu.text.Ref = .{ .name = .@"shop.status.sell_quantity" };
const layout: ShopView = @import("shop.zon");
var view: ShopView = undefined;
var quantity: u32 = 1;
var hintBuffer: [128]u8 = undefined;
var origin: zhu.Vector2 = undefined;
var current: config.Shop = undefined;
var rows: [maxRows]widget.Button = undefined;
var offers: [Inventory.capacity]config.Shop.Entry = undefined;

fn selling() bool {
    return view.mode.selected == 1;
}

fn entries() []const config.Shop.Entry {
    return if (selling()) offers[0..view.list.items.len] else current.entries;
}

pub fn open(id: config.Shop.Id) void {
    current = config.Shop.get(id);
    view = layout;
    origin = zhu.camera.place(view.panel.size, .center);
    showGoods();
}

fn showGoods() void {
    std.debug.assert(current.entries.len > 0);
    for (current.entries, 0..) |entry, i| setRow(i, entry.item, i);
    setList(current.entries.len);
    setQuantity(1, buyLimit());
}

fn showInventory(inv: *const Inventory, selected: usize) void {
    var count: usize = 0;
    for (&inv.bag.store.stacks, 0..) |slot, index| {
        const stack = slot orelse continue;
        const price = config.Shop.sellPrice(stack.item) orelse continue;
        offers[count] = .{ .item = stack.item, .price = price };
        // 跳过空槽和不可出售的物品后，行号与槽位不再对应。
        setRow(count, stack.item, index);
        count += 1;
    }
    setList(count);
    if (count == 0) {
        view.hint.text = .empty;
        return;
    }
    view.list.selected = @min(selected, count - 1);
    setQuantity(1, quantityLimit(inv));
    revealSelection();
}

fn setRow(i: usize, item: config.Item.Id, index: usize) void {
    const button = &rows[i];
    button.* = view.row.button;
    button.event = @intCast(index);
    button.label = .{ .name = config.Item.get(item).name };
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

fn buyLimit() u32 {
    const entry = current.entries[view.list.selected.?];
    return @min(config.Item.get(entry.item).limit, 99);
}

fn quantityLimit(inv: *const Inventory) u32 {
    if (!selling()) return buyLimit();
    const slot = rows[view.list.selected.?].event;
    return inv.bag.get(slot).?.count;
}

fn setQuantity(requested: u32, limit: u32) void {
    quantity = std.math.clamp(requested, 1, limit);
    // 点击数量箭头后，键盘和手柄确认仍对应交易按钮。
    view.actions.selected = 2;
    if (limit == 1) {
        view.actions.disabled = layout.actions.disabled;
    } else if (quantity == 1) {
        view.actions.disabled = &.{0};
    } else if (quantity == limit) {
        view.actions.disabled = &.{1};
    } else {
        view.actions.disabled = &.{};
    }
    view.hint.text = if (selling()) sellHint else layout.hint.text;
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
    updateList(inv);
    if (view.list.selected != null) {
        const less = zhu.key.anyPressed(&.{ .Q, .PAD_LB });
        const more = zhu.key.anyPressed(&.{ .E, .PAD_RB });
        if (less != more) {
            const requested = if (less) quantity - 1 else quantity +| 1;
            setQuantity(requested, quantityLimit(inv));
        }
    }

    // 交互按下推进对白，松开时不能同时确认交易。
    const enter = zhu.key.anyPressed(&.{ .ENTER, .SPACE });
    const confirm = enter or zhu.action.pressed(.interact);
    const nav: widget.ButtonGroup.Nav = .{
        .confirm = confirm and view.list.selected != null,
    };
    const action = view.actions.update(origin, .{ .nav = nav }) orelse return false;
    switch (action) {
        0 => return true,
        1 => setQuantity(quantity - 1, quantityLimit(inv)),
        2 => setQuantity(quantity + 1, quantityLimit(inv)),
        3 => if (selling()) sell(inv) else buy(inv),
        else => unreachable,
    }
    return false;
}

fn buy(inv: *Inventory) void {
    const entry = current.entries[view.list.selected.?];
    const count = quantity;
    inv.buy(entry, count) catch |err| {
        const message: zhu.i18n.Name = switch (err) {
            error.NotEnoughGold => .@"shop.failure.insufficient_gold",
            error.BagFull => .@"shop.failure.inventory_full",
        };
        view.hint.text = .{ .name = message };
        return;
    };
    setQuantity(1, buyLimit());
    showSuccess(.@"shop.success.buy_stack", entry.item, count);
}

fn sell(inv: *Inventory) void {
    const i = view.list.selected.?;
    const slot = rows[i].event;
    const item = offers[i].item;
    const count = quantity;
    inv.sell(slot, item, count) catch |err| {
        showInventory(inv, i);
        const message: zhu.i18n.Name = switch (err) {
            error.NotForSale => .@"shop.failure.item_not_sellable",
            error.MissingItem => .@"shop.failure.insufficient_item_count",
            error.GoldOverflow => .@"shop.failure.gold_overflow",
        };
        view.hint.text = .{ .name = message };
        return;
    };
    if (inv.bag.get(slot)) |stack| {
        setQuantity(1, stack.count);
    } else {
        showInventory(inv, i);
    }
    showSuccess(.@"shop.success.sell_stack", item, count);
}

fn showSuccess(name: zhu.i18n.Name, item: config.Item.Id, count: u32) void {
    const itemName = zhu.i18n.get(config.Item.get(item).name);
    const args = .{ .item = itemName, .quantity = count };
    view.hint.text = .{ .text = zhu.i18n.format(&hintBuffer, name, args) };
}

fn updateList(inv: *const Inventory) void {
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
    if (previous != list.selected) setQuantity(1, quantityLimit(inv));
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
    view.title.drawI18n(current.title, origin);
    const inv = world.getResourcePtr(Inventory).?;
    view.balance.drawI18nFmt(.@"shop.gold_label", .{ .amount = inv.gold }, origin);
    view.greeting.drawI18n(current.greeting, origin);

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
        const icon = zhu.image(config.Item.get(entry.item).icon);
        zhu.batch.drawImage(icon, pos.add(view.row.icon), .{});
    }
    list.drawText(start);
    for (entries(), list.items) |entry, button| {
        const pos = start.add(button.shape.toRect().min);
        const price = .{ .amount = entry.price };
        view.row.price.drawI18nFmt(.@"shop.gold_value", price, pos);
    }
}

fn drawDetail(inv: *const Inventory, entry: config.Shop.Entry, index: usize) void {
    const detail = &view.detail;
    const pos = origin.add(detail.position);
    const id = entry.item;
    const item = config.Item.get(id);
    detail.name.drawI18n(item.name, pos);
    detail.description.drawI18n(item.description, pos);
    detail.divider.draw(pos);
    for (detail.captions) |caption| caption.draw(pos);
    const price = .{ .amount = entry.price };
    detail.price.drawI18nFmt(.@"shop.gold_value", price, pos);
    const total = @as(u64, entry.price) * quantity;
    detail.total.drawI18nFmt(.@"shop.gold_value", .{ .amount = total }, pos);
    detail.quantity.drawI18nFmt(.@"shop.quantity", .{ .quantity = quantity }, pos);

    const bag = &inv.bag;
    const owned = if (selling()) bag.get(index).?.count else bag.count(id);
    detail.owned.drawFmt("{d}", .{owned}, pos);

    var balance = inv.gold;
    if (selling()) {
        balance = inv.previewSell(index, id, quantity) catch
            return detail.balance.draw(pos);
    } else {
        if (balance < total) return detail.balance.draw(pos);
        balance -= @intCast(total);
    }
    detail.balance.drawI18nFmt(.@"shop.gold_value", .{ .amount = balance }, pos);
}
