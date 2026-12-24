const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const config = @import("../config.zig");
const Inventory = @import("../resource.zig").Inventory;

const widget = zhu.extend.widget;

const ShopView = struct {
    overlay: zhu.Color,
    panel: widget.Panel,
    title: widget.Label,
    balance: widget.Label,
    greeting: widget.Label,
    mode: widget.ButtonGroup,
    category: widget.ButtonGroup,
    focusFill: zhu.Color,
    listFocusFill: zhu.Color,
    focusBorder: zhu.Color,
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
    quantityArea: zhu.Rect,
    hint: widget.Label,
};

const maxRows = blk: {
    var count: usize = Inventory.capacity;
    for (std.enums.values(config.Shop.Id)) |id| {
        count = @max(count, config.Shop.get(id).entries.len);
    }
    break :blk count;
};

const Focus = enum { mode, category, list, quantity, trade, leave };
const Selection = struct { row: usize = 0, count: u32 = 1 };
const TradeError = Inventory.BuyError || Inventory.SellError;
const layout: ShopView = @import("shop.zon");

var view: ShopView = undefined;
var origin: zhu.Vector2 = undefined;
var current: config.Shop = undefined;
var focus: Focus = undefined;
var otherMode: Selection = undefined;
var quantity: u32 = undefined;
var balanceAfter: ?u32 = null;
var rows: [maxRows]widget.Button = undefined;
var disabled: [3]usize = undefined;
var hintBuffer: [128]u8 = undefined;

fn selling() bool {
    return view.mode.selected == 1;
}

fn equipment() bool {
    return view.category.selected == 1;
}

pub fn open(world: *const ecs.World, id: config.Shop.Id) void {
    current = config.Shop.get(id);
    view = layout;
    origin = zhu.camera.place(view.panel.size, .center);
    focus = .list;
    otherMode = .{};
    rebuild(world.getResource(Inventory), .{});
}

fn modeText(buy: zhu.i18n.Name, sell: zhu.i18n.Name) zhu.i18n.Name {
    return if (selling()) sell else buy;
}

fn emptyText() zhu.i18n.Name {
    if (equipment()) {
        return modeText(.@"shop.empty.buy_equipment", .@"shop.empty.sell_equipment");
    }
    return modeText(.@"shop.empty.buy_consumable", .@"shop.empty.sell_consumable");
}

// 行事件保留原始货架索引或背包槽位，筛选只改变行的排列。
fn rebuild(inv: *const Inventory, selection: Selection) void {
    var count: usize = 0;
    const len = if (selling()) Inventory.capacity else current.entries.len;
    for (0..len) |index| {
        const id = itemAt(inv, index) orelse continue;
        const item = config.Item.get(id);
        if ((item.category == .@"item.category.equipment") != equipment()) continue;

        const button = &rows[count];
        button.* = view.row.button;
        button.event = @intCast(index);
        button.label = .{ .name = item.name };
        const y = @as(f32, @floatFromInt(count)) * view.row.step;
        button.shape.move(.xy(0, y));
        count += 1;
    }

    view.list = layout.list;
    view.list.items = rows[0..count];
    view.scroll = layout.scroll;
    view.scroll.content = @as(f32, @floatFromInt(count)) * view.row.step;
    view.actions = layout.actions;
    if (count == 0) {
        view.list.selected = null;
        focus = .category;
    } else {
        view.list.selected = @min(selection.row, count - 1);
        revealSelection();
    }
    refresh(inv, selection.count);
}

fn itemAt(inv: *const Inventory, index: usize) ?config.Item.Id {
    if (!selling()) return current.entries[index].item;
    const stack = inv.bag.get(index) orelse return null;
    return stack.item;
}

fn priceAt(index: usize, item: config.Item.Id) ?u32 {
    if (selling()) return config.Shop.sellPrice(item);
    return current.entries[index].price;
}

fn focusHint(fixed: bool) zhu.i18n.Name {
    return switch (focus) {
        .mode => .@"shop.status.focus.mode_toggle",
        .category => .@"shop.status.focus.category_tabs",
        .list => modeText(
            .@"shop.status.focus.entry_list_buy",
            .@"shop.status.focus.entry_list_sell",
        ),
        .quantity => if (fixed) modeText(
            .@"shop.status.focus.quantity_fixed_buy",
            .@"shop.status.focus.quantity_fixed_sell",
        ) else modeText(
            .@"shop.status.focus.quantity_buy",
            .@"shop.status.focus.quantity_sell",
        ),
        .trade => modeText(
            .@"shop.status.focus.primary_buy",
            .@"shop.status.focus.primary_sell",
        ),
        .leave => .@"shop.leave",
    };
}

fn failure(err: TradeError) zhu.i18n.Name {
    return switch (err) {
        error.NotEnoughGold => .@"shop.failure.insufficient_gold",
        error.BagFull => .@"shop.failure.inventory_full",
        error.NotForSale => .@"shop.failure.item_not_sellable",
        error.MissingItem => .@"shop.failure.insufficient_item_count",
        error.GoldOverflow => .@"shop.failure.gold_overflow",
    };
}

fn preview(inv: *const Inventory, index: usize) TradeError!u32 {
    if (selling()) return inv.previewSell(index, inv.bag.get(index).?.item, quantity);
    var next = inv.*;
    try next.buy(current.entries[index], quantity);
    return next.gold;
}

fn quantityLimit(inv: *const Inventory, index: usize) u32 {
    if (selling()) return inv.bag.get(index).?.count;
    const item = config.Item.get(current.entries[index].item);
    return @min(item.limit, 99);
}

fn refresh(inv: *const Inventory, requested: u32) void {
    view.actions.selected = switch (focus) {
        .trade => 2,
        .leave => 3,
        else => null,
    };
    const row = view.list.selected orelse {
        quantity = 0;
        view.actions.disabled = &.{ 0, 1, 2 };
        const hint = if (focus == .leave) .@"shop.leave" else emptyText();
        view.hint.text = .{ .name = hint };
        return;
    };
    const index = rows[row].event;
    const limit = quantityLimit(inv, index);
    quantity = std.math.clamp(requested, 1, limit);
    view.hint.text = .{ .name = focusHint(limit == 1) };
    balanceAfter = preview(inv, index) catch |err| failed: {
        if (focus != .leave) view.hint.text = .{ .name = failure(err) };
        break :failed null;
    };

    const blocked = [_]bool{ quantity == 1, quantity == limit, balanceAfter == null };
    var count: usize = 0;
    for (blocked, 0..) |block, i| {
        if (!block) continue;
        disabled[count] = i;
        count += 1;
    }
    view.actions.disabled = disabled[0..count];
}

pub fn update(world: *ecs.World) bool {
    if (zhu.action.released(.cancel)) return true;
    const inv = world.getResource(Inventory);
    const horizontal: widget.ButtonGroup.Nav = .{
        .left = zhu.action.pressed(.left),
        .right = zhu.action.pressed(.right),
    };
    const vertical: widget.ButtonGroup.Nav = .{
        .up = zhu.action.pressed(.up),
        .down = zhu.action.pressed(.down),
    };
    const confirm = zhu.key.anyPressed(&.{ .ENTER, .SPACE, .PAD_SOUTH });

    const mode = view.mode.selected;
    _ = view.mode.update(origin, .{ .nav = if (focus == .mode) horizontal else .none });
    if (mode != view.mode.selected) {
        const row = view.list.selected orelse 0;
        const previous = Selection{ .row = row, .count = quantity };
        if (focus != .mode) focus = .list;
        rebuild(inv, otherMode);
        otherMode = previous;
        return false;
    }

    const category = view.category.selected;
    const tabs = if (focus == .category) horizontal else widget.ButtonGroup.Nav.none;
    _ = view.category.update(origin, .{ .nav = tabs });
    if (category != view.category.selected) {
        rebuild(inv, .{});
        return false;
    }

    const list = &view.list;
    const previous = list.selected;
    _ = view.scroll.update(origin);
    const clicked = list.update(view.scroll.contentOrigin(origin), .{
        .press = view.scroll.press(),
        .nav = if (focus == .list) vertical else .none,
        .clip = view.scroll.rect.offset(origin),
    });
    if (clicked != null) focus = .list;
    if (previous != list.selected or clicked != null) {
        if (clicked == null) revealSelection();
        refresh(inv, if (previous != list.selected) 1 else quantity);
        return false;
    }

    const action = view.actions.update(origin, .{
        .nav = .{ .confirm = confirm },
    });
    if (action) |event| {
        switch (event) {
            0 => return true,
            1, 2 => {
                focus = .quantity;
                adjust(inv, event == 2);
            },
            3 => trade(inv),
            else => unreachable,
        }
        return false;
    }

    const before = focus;
    switch (focus) {
        .mode => if (vertical.down or confirm) {
            focus = .category;
        },
        .category => {
            if (vertical.up) focus = .mode;
            if (vertical.down or confirm) {
                focus = if (list.selected == null) .leave else .list;
            }
        },
        .list => {
            if (horizontal.left) focus = .category;
            if (horizontal.right) focus = .quantity;
            if (confirm) focus = .trade;
        },
        .quantity => {
            if (vertical.up) focus = .list;
            if (vertical.down or confirm) focus = .trade;
            if (horizontal.left != horizontal.right) adjust(inv, horizontal.right);
        },
        .trade => {
            if (vertical.up) focus = .quantity;
            if (horizontal.left) focus = .list;
            if (horizontal.right) focus = .leave;
        },
        .leave => {
            if (vertical.up or horizontal.left) {
                focus = if (vertical.up) .quantity else .trade;
                if (list.selected == null) focus = .category;
            }
        },
    }
    if (before != focus) refresh(inv, quantity);
    return false;
}

fn adjust(inv: *const Inventory, more: bool) void {
    const requested = if (more) quantity +| 1 else quantity - 1;
    refresh(inv, requested);
}

fn commit(inv: *Inventory, index: usize, item: config.Item.Id) TradeError!void {
    if (selling()) return inv.sell(index, item, quantity);
    return inv.buy(current.entries[index], quantity);
}

fn trade(inv: *Inventory) void {
    const row = view.list.selected.?;
    const index = rows[row].event;
    const item = itemAt(inv, index).?;
    const count = quantity;
    commit(inv, index, item) catch |err| {
        refresh(inv, count);
        view.hint.text = .{ .name = failure(err) };
        return;
    };

    if (selling()) {
        rebuild(inv, .{ .row = row });
    } else {
        refresh(inv, 1);
    }
    const name = modeText(.@"shop.success.buy_stack", .@"shop.success.sell_stack");
    const itemName = zhu.i18n.get(config.Item.get(item).name);
    const args = .{ .item = itemName, .quantity = count };
    view.hint.text = .{ .text = zhu.i18n.format(&hintBuffer, name, args) };
}

fn revealSelection() void {
    const i = view.list.selected orelse return;
    const scroll = &view.scroll;
    const row = rows[i].shape.toRect();
    const min = row.max().y - scroll.rect.size.y;
    scroll.offset = std.math.clamp(scroll.offset, min, row.min.y);
}

pub fn draw(world: *const ecs.World) void {
    const inv = world.getResource(Inventory);
    zhu.batch.drawShape(zhu.camera.windowRect(), .{ .color = view.overlay });
    view.panel.draw(origin);
    view.title.drawI18n(current.title, origin);
    view.balance.drawI18nNamed(.@"shop.gold_label", .{ .amount = inv.gold }, origin);
    view.greeting.drawI18n(current.greeting, origin);

    drawTabs(&view.mode, .mode);
    drawTabs(&view.category, .category);
    if (view.list.selected != null) {
        drawList(inv);
        view.scroll.drawBar(origin);
    } else {
        view.empty.drawI18n(emptyText(), origin);
    }

    if (focus == .quantity) drawFocus(view.quantityArea);
    if (view.actions.selected) |index| {
        drawFocus(view.actions.items[index].shape.toRect());
    }
    drawDetail(inv);
    view.actions.draw(origin);
    const mode = view.mode.items[view.mode.selected.?];
    view.actions.drawLabel(origin, 2, mode.label.toText());
    view.hint.draw(origin);
}

fn drawTabs(group: *const widget.ButtonGroup, area: Focus) void {
    const tabs = group.items;
    if (focus == area) {
        const first = tabs[0].shape.toRect();
        const last = tabs[tabs.len - 1].shape.toRect();
        drawFocus(.fromMax(first.min, last.max()));
    }
    group.draw(origin);
    const rect = tabs[group.selected.?].shape.toRect();
    view.tabMark.draw(origin.add(rect.min));
}

fn drawFocus(area: zhu.Rect) void {
    const rect = area.offset(origin);
    const fill = if (focus == .list) view.listFocusFill else view.focusFill;
    zhu.batch.drawShape(rect.pad(.all(-3)), .{ .color = fill });
    zhu.batch.drawRectBorder(rect.pad(.all(-2)), .{
        .color = view.focusBorder,
        .width = 0.5,
    });
}

fn drawList(inv: *const Inventory) void {
    if (focus == .list) drawFocus(view.scroll.rect);
    const clip = view.scroll.begin(origin) orelse return;
    defer clip.end();
    const start = view.scroll.contentOrigin(origin);
    const list = &view.list;
    list.drawImage(start);
    for (list.items) |button| {
        const pos = button.shape.toRect().min.add(start);
        const id = itemAt(inv, button.event).?;
        const icon = zhu.image(config.Item.get(id).icon);
        const opacity: f32 = if (priceAt(button.event, id) == null) 0.6 else 1;
        const color = zhu.Color.white.scaleAlpha(opacity);
        zhu.batch.drawImage(icon, pos.add(view.row.icon), .{ .color = color });
    }
    for (list.items, 0..) |button, i| {
        const pos = button.shape.toRect().min.add(start);
        const id = itemAt(inv, button.event).?;
        const style = list.buttonStyle(i);
        if (priceAt(button.event, id)) |amount| {
            button.drawText(start, style.get(list.buttonState(i)));
            const args = .{ .amount = amount };
            view.row.price.drawI18nNamed(.@"shop.gold_value", args, pos);
        } else {
            button.drawText(start, style.get(.disabled));
            view.row.price.drawText("--", pos);
        }
    }
}

fn drawDetail(inv: *const Inventory) void {
    const detail = &view.detail;
    const pos = origin.add(detail.position);
    detail.divider.draw(pos);
    const ownedLabel = modeText(.@"shop.detail.owned", .@"shop.detail.in_slot");
    for (detail.captions, 0..) |caption, i| {
        if (i == 1) caption.drawI18n(ownedLabel, pos) else caption.draw(pos);
    }
    detail.quantity.drawI18nNamed(.@"shop.quantity", .{ .quantity = quantity }, pos);

    const row = view.list.selected orelse {
        detail.name.drawI18n(emptyText(), pos);
        const message = modeText(
            .@"shop.detail.no_purchasable_goods",
            .@"shop.detail.nothing_to_sell",
        );
        detail.description.drawI18n(message, pos);
        detail.owned.drawText("0", pos);
        detail.price.drawText("-", pos);
        detail.total.drawText("-", pos);
        detail.balance.drawText("-", pos);
        return;
    };
    const index = rows[row].event;
    const id = itemAt(inv, index).?;
    const item = config.Item.get(id);
    detail.name.drawI18n(item.name, pos);
    const description = &detail.description;
    const end = pos.add(description.position);
    const width = description.option.max;
    const area = zhu.Rect.init(end.addX(-width), .xy(width, 34));
    _ = zhu.text.drawIn(zhu.i18n.get(item.description), area, description.option);
    const owned = if (selling()) inv.bag.get(index).?.count else inv.bag.count(id);
    detail.owned.drawFmt("{d}", .{owned}, pos);
    if (priceAt(index, id)) |price| {
        detail.price.drawI18nNamed(.@"shop.gold_value", .{ .amount = price }, pos);
        const total = @as(u64, price) * quantity;
        detail.total.drawI18nNamed(.@"shop.gold_value", .{ .amount = total }, pos);
    } else {
        detail.price.drawText("--", pos);
        detail.total.drawText("-", pos);
    }
    const balance = balanceAfter orelse inv.gold;
    detail.balance.drawI18nNamed(.@"shop.gold_value", .{ .amount = balance }, pos);
}
