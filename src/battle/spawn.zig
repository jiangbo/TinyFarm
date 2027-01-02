const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const config = @import("../config.zig");
const resource = @import("../resource.zig");

const World = ecs.World;
const Visual = zhu.motion.Visual;
const Position = component.Position;
const Actor = component.actor.Actor;

pub const Side = enum {
    enemy,
    party,

    pub fn opponent(self: Side) Side {
        return if (self == .party) .enemy else .party;
    }
};

pub const maxMonsters = blk: {
    var count: usize = 0;
    for (std.enums.values(config.Troop)) |troop| count = @max(count, troop.count());
    break :blk count;
};

// 站位在整场战斗中保持不变，倒下的单位也保留实体。
pub const Units = struct {
    party: [resource.Party.maxSlots]ecs.Entity,
    enemies: [maxMonsters]ecs.Entity,

    pub fn get(self: *const Units, side: Side, index: usize) ecs.Entity {
        return switch (side) {
            .party => self.party[index],
            .enemy => self.enemies[index],
        };
    }
};

// 仅用作 current 的键，记录菜单当前指向的参战实体。
pub const Targeted = struct {};

// 结算成功后挂在实际目标上，行动结束时移除。
pub const ActionTarget = struct {};

// 仅在行动期间挂在行动者上，命中和受击表现共用这段时间。
pub const Motion = struct {
    elapsed: f32 = 0,
    impact: f32,
    duration: f32,
    kind: union(enum) {
        attack: zhu.Vector2,
        cast: zhu.Vector2,
        item,
        escape,
    },
};

pub const Enemy = struct { id: config.Enemy.Id, number: u8 };

pub const Round = struct { number: u32 = 1 };

pub const Turn = struct {
    agi: i32,

    fn init(agi: i32) Turn {
        return .{ .agi = @max(1, agi) };
    }

    fn faster(_: void, a: Turn, b: Turn) bool {
        return a.agi > b.agi;
    }
};

pub const Guarding = struct {};

pub const Name = ecs.StringId(.battle_name);

pub fn unitName(world: *const World, entity: ecs.Entity) []const u8 {
    return world.get(entity, Name).string(world);
}

pub const Portrait = struct { image: zhu.Image };

pub const Sprite = struct {
    const scale = 2;
    pub const size = zhu.Vector2.all(32 * scale);
    pub const player = init(
        .{ .facing = .left, .rows = config.player.rows },
        config.player.animations.idle.?,
        config.player.offset,
    );

    idle: zhu.Animation,
    animator: zhu.Animator,
    offset: zhu.Vector2,
    row: u8,
    flip: bool,
    shadow: enum { hidden, normal, highlighted } = .normal,
    shadowOffset: zhu.Vector2 = .zero,

    fn init(actor: Actor, idle: zhu.Animation, offset: zhu.Vector2) Sprite {
        return .{
            .idle = idle,
            .animator = idle.animator(),
            .offset = offset.scale(scale),
            .row = actor.frameRow(),
            .flip = actor.flip(),
        };
    }

    fn member(id: resource.Party.ActorId) Sprite {
        const npc = switch (id) {
            .player => return player,
            .lyria => config.characters.lyria,
            .tori => config.characters.tori,
        };
        const actor: Actor = .{ .facing = .left, .rows = npc.rows };
        return Sprite.init(actor, npc.animations.idle.?, npc.offset);
    }
};

pub const Vitals = struct {
    hp: i32,
    displayHp: i32, // 行动结算先修改 hp，命中时再同步显示值。
    mp: i32,
    maxHp: i32,
    maxMp: i32,

    fn init(stats: config.Stats, hp: i32, mp: i32) Vitals {
        return .{
            .hp = hp,
            .displayHp = hp,
            .mp = mp,
            .maxHp = stats.mhp,
            .maxMp = stats.mmp,
        };
    }

    pub fn recoverHp(self: *Vitals, amount: i32) void {
        std.debug.assert(amount >= 0);
        self.hp = @min(self.maxHp, self.hp + amount);
    }
};

pub const HealthBar = struct {
    pub const fadeTime = 0.35;

    offsetY: f32,
    ratio: f32,
    remaining: f32 = 0,
};

pub fn healthBar(world: *World, entity: ecs.Entity) ?*HealthBar {
    if (!resource.settings.battle.showEnemyHpBar) return null;
    if (world.getPtr(entity, ?HealthBar)) |bar| return bar;
    if (!world.has(entity, Enemy)) return null;
    const sprite = world.getPtr(entity, Sprite);
    const vitals = world.get(entity, Vitals);
    world.add(entity, HealthBar{
        .offsetY = sprite.offset.y,
        .ratio = zhu.ratio(vitals.displayHp, vitals.maxHp),
    });
    return world.getPtr(entity, HealthBar);
}

pub const DamagePopup = struct {
    buffer: [12]u8,
    len: u8,
    color: zhu.Color,
};

const PopupMotion = struct {
    duration: f32,
    move: zhu.motion.Move,
    fade: zhu.motion.Fade,
    zoom: zhu.motion.Zoom,

    const damage = init(false);
    const heal = init(true);

    fn init(healing: bool) PopupMotion {
        const duration: f32 = if (healing) 0.75 else 0.85;
        const rise: f32 = if (healing) 28 else 36;
        const fadeStart: f32 = if (healing) 0.60 else 0.65;
        const peak: f32 = if (healing) 1.14 else 1.24;
        // 两种飘字都在 0.12 秒达到峰值。
        const peakAt = 0.12 / duration;
        return .{
            .duration = duration,
            .move = .{ .keys = &.{
                .{ .at = 0, .value = .xy(0, -52) },
                .{ .at = 1, .value = .xy(0, -52 - rise), .ease = .cubeOut },
            } },
            .fade = .{ .keys = &.{
                .{ .at = fadeStart, .value = 1 },
                .{ .at = 1, .value = 0, .ease = .smoothstep },
            } },
            .zoom = .{ .keys = &.{
                .{ .at = 0, .value = 0.78 },
                .{ .at = peakAt, .value = peak, .ease = .smoothstep },
                .{ .at = 1, .value = 1, .ease = .smoothstep },
            } },
        };
    }
};

pub fn damagePopup(world: *World, anchor: Position, change: i32, elapsed: f32) void {
    const heal = change > 0;
    const motion = if (heal) PopupMotion.heal else PopupMotion.damage;
    const timer: zhu.Timer = .{ .duration = motion.duration, .elapsed = elapsed };
    if (!timer.isRunning()) return;

    var popup: DamagePopup = undefined;
    const prefix = if (heal) "+" else "";
    const text = zhu.format(&popup.buffer, "{s}{d}", .{ prefix, @abs(change) });
    popup.len = @intCast(text.len);
    popup.color = if (heal) .rgb(77, 255, 107) else .rgb(255, 46, 41);
    _ = world.spawn(.{
        anchor,      timer,       popup,
        motion.move, motion.fade, motion.zoom,
        Visual{},
    });
}

pub fn enter(
    world: *World,
    sceneWorld: *const World,
    enemy: ecs.Entity,
    playerPortrait: zhu.Image,
) config.Troop {
    var units: Units = undefined;
    const party = sceneWorld.getResourcePtr(resource.Party);
    const avatar = sceneWorld.getResourcePtr(resource.Avatar);
    const members = party.activeMembers();
    for (members, 0..) |id, i| {
        const pos = position(.party, i, members.len);
        const member = party.member(id);
        const stats = party.status.get(id).stats;
        const vitals = Vitals.init(stats, member.hp, member.mp);
        const turn = Turn.init(stats.agi);
        const sprite = Sprite.member(id);
        const name = world.stringId(Name, avatar.memberName(id));
        const portraitName = config.Actor.get(id).portrait;
        const image = if (portraitName) |value| zhu.image(value) else playerPortrait;
        const portrait = Portrait{ .image = image };
        units.party[i] = world.spawn(.{
            id, name, pos, sprite, Visual{}, portrait, vitals, stats, turn,
        });
    }

    const troop = sceneWorld.get(enemy, component.map.Encounter).troop;
    // 在地图角色的副本上切换到战斗待机姿态。
    var actor = sceneWorld.get(enemy, Actor);
    actor.action = .idle;
    actor.facing = .down;
    const image = actor.animation().image(actor.frameRow(), 0).?;
    const portrait = Portrait{ .image = image };
    actor.facing = .right;
    const offset = sceneWorld.get(enemy, component.render.Sprite).offset;
    var sprite = Sprite.init(actor, actor.animation(), offset);
    const monster = troop.enemy();
    sprite.shadowOffset = monster.visual.shadowOffset;

    const enemyId = troop.enemyId();
    const baseName = zhu.i18n.get(monster.name);
    const stats = monster.stats;
    const vitals = Vitals.init(stats, stats.mhp, stats.mmp);
    const turn = Turn.init(stats.agi);
    const count = troop.count();
    for (0..count) |i| {
        const pos = position(.enemy, i, count);
        const identity = Enemy{ .id = enemyId, .number = @intCast(i + 1) };
        var buffer: [96]u8 = undefined;
        var text = baseName;
        if (identity.number > 1) {
            text = zhu.format(&buffer, "{s} {d}", .{ baseName, identity.number });
        }
        const name = world.stringId(Name, text);
        units.enemies[i] = world.spawn(.{
            identity, name, pos, sprite, Visual{}, portrait, vitals, stats, turn,
        });
    }
    // 同敏捷时保持入场顺序，队员在前，敌人在后。
    world.sort(Turn, {}, Turn.faster);
    world.addResource(units);
    world.addResource(Round{});
    return troop;
}

fn position(side: Side, index: usize, count: usize) Position {
    // 以队伍中点为原点，偶数人数时中心落在中间两人之间。
    // 两侧都从上往下排列，按索引绘制即可让下方角色遮住上方角色。
    const center = Position.xy(if (side == .party) 480 else 160, 172);
    const step: Position = if (side == .party) .xy(18, 28) else .xy(-18, 30);
    const middle = @as(f32, @floatFromInt(count - 1)) * 0.5;
    const distance = @as(f32, @floatFromInt(index)) - middle;
    var pos = center.add(step.scale(distance));
    pos.y = std.math.clamp(pos.y, 96, 226);
    return pos;
}
