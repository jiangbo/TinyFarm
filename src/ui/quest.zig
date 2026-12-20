const zhu = @import("zhu");
const ecs = @import("ecs");

const config = @import("../config.zig");
const QuestOffer = @import("../component.zig").event.OpenPopup.QuestOffer;
const resource = @import("../resource.zig");

const widget = zhu.extend.widget;
const Action = enum(u16) { accept, decline };

const layout: struct {
    overlay: zhu.Color,
    panel: widget.Panel,
    speaker: widget.Label,
    offer: widget.Label,
    card: widget.Panel,
    title: widget.Label,
    description: widget.Label,
    objectiveTitle: widget.Label,
    objective: widget.Label,
    rewardTitle: widget.Label,
    reward: widget.Label,
    actions: widget.ButtonGroup,
    normal: widget.Button.Style,
    hover: widget.Button.Style,
    pressed: widget.Button.Style,
} = @import("quest.zon");

var offer: QuestOffer = undefined;
var origin: zhu.Vector2 = undefined;
var actions: widget.ButtonGroup = undefined;
var offsets: [layout.actions.items.len]zhu.Tween(zhu.Vector2) = undefined;
var colors: [layout.actions.items.len]zhu.Tween(zhu.Color) = undefined;

pub fn open(request: QuestOffer) void {
    offer = request;
    origin = zhu.camera.place(layout.panel.size, .center);
    actions = layout.actions;
    for (actions.items, 0..) |_, i| {
        const style = actionStyle(i);
        offsets[i] = .initAt(style.offset, 0.08, .cubeOut);
        colors[i] = .initAt(style.text.color, 0.08, .cubeOut);
    }
}

fn actionStyle(index: usize) widget.Button.Style {
    const state = actions.buttonState(index);
    if (state == .pressed) return layout.pressed;
    if (zhu.window.lastDevice == .mouse) {
        return if (actions.hovered() == index) layout.hover else layout.normal;
    }
    return if (state == .selected) layout.hover else layout.normal;
}

pub fn update(world: *ecs.World, delta: f32) bool {
    if (zhu.key.anyReleased(&.{ .ESCAPE, .PAD_EAST })) return true;

    const nav: widget.ButtonGroup.Nav = .{
        .left = zhu.action.pressed(.left),
        .right = zhu.action.pressed(.right),
        .confirm = zhu.key.anyPressed(&.{ .ENTER, .SPACE, .PAD_SOUTH }),
    };
    if (actions.update(origin, .{ .nav = nav })) |event| {
        switch (@as(Action, @fromBackingInt(event))) {
            .accept => _ = world.getResource(resource.Quest).accept(offer.id),
            .decline => {},
        }
        return true;
    }

    for (actions.items, 0..) |_, i| {
        const style = actionStyle(i);
        offsets[i].retarget(style.offset);
        colors[i].retarget(style.text.color);
        _ = offsets[i].update(delta);
        _ = colors[i].update(delta);
    }
    return false;
}

pub fn draw() void {
    const current = config.Quest.get(offer.id);
    zhu.batch.drawShape(zhu.camera.windowRect(), .{ .color = layout.overlay });
    layout.panel.draw(origin);
    layout.speaker.drawI18n(offer.speaker, origin);
    // 教程的任务未配置单独的邀请语，使用任务说明。
    layout.offer.drawI18n(current.description, origin);
    layout.card.draw(origin);
    layout.title.drawI18n(current.title, origin);
    layout.description.drawI18n(current.description, origin);
    layout.objectiveTitle.draw(origin);
    switch (current.objective) {
        .defeat => |target| {
            const enemy = zhu.i18n.get(config.Enemy.get(target.enemy).name);
            const key = .@"quest_offer.objective.defeat_enemy_count";
            const args = .{ .enemy = enemy, .count = target.count };
            layout.objective.drawI18nFmt(key, args, origin);
        },
    }

    layout.rewardTitle.draw(origin);
    drawRewards(current.reward);
    for (actions.items, 0..) |item, i| {
        var button = item;
        button.normal = actionStyle(i);
        button.normal.offset = offsets[i].value();
        button.normal.text.color = colors[i].value();
        button.drawImage(.normal, origin);
        button.drawText(.normal, origin);
    }
}

fn drawRewards(reward: config.Quest.Reward) void {
    var buffer: [256]u8 = undefined;
    var len: usize = 0;
    if (reward.gold > 0) {
        const args = .{ .amount = reward.gold };
        len = zhu.i18n.format(&buffer, .@"quest_offer.reward.gold", args).len;
    }
    for (reward.items) |stack| {
        if (len > 0) {
            @memcpy(buffer[len..][0..3], " / ");
            len += 3;
        }
        const name = zhu.i18n.get(config.Item.get(stack.item).name);
        const args = .{ .item = name, .count = stack.count };
        len += zhu.i18n.format(buffer[len..], .@"quest_offer.reward.item", args).len;
    }
    if (len == 0) return layout.reward.drawI18n(.@"quest_offer.reward.none", origin);
    layout.reward.drawText(buffer[0..len], origin);
}
