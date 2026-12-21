CAREER_FILE :: "career_v2.sav";
Career :: struct {
    balance: int;
    levels: [5]int;
}
g_career: Career;
g_bankDone: bool;
g_saveFailed: bool;
g_shopHover: int = -1;

UpgradeCost :: (level: int) -> int { return 50 + 25 * level; }

LoadCareer :: () {
    bytes, ok := read_entire_file(CAREER_FILE, log_errors=false);
    if ok {
        defer free(bytes.data);
        if bytes.count != size_of(Career) return;
        saved := (cast(*Career)bytes.data).*;
        if saved.balance < 0 return;
        for level : saved.levels {
            if level < 0 || level > 10 return;
        }
        g_career = saved;
        return;
    }
    // Convert the old automatic ranks into a full score refund.
    old, found := read_entire_file("career_v1.sav", log_errors=false);
    if !found return;
    defer free(old.data);
    if old.count != size_of(int) return;
    points := (cast(*int)old.data).*;
    if points >= 0 && points <= 1000000000000 g_career.balance = points;
}

SaveCareer :: () {
    g_saveFailed = !write_entire_file(CAREER_FILE, *g_career, size_of(Career));
}

BankRun :: () {
    if g_bankDone return;
    g_bankDone = true;
    g_career.balance += g_score;
    SaveCareer();
}

BuyUpgrade :: (slot: int) -> bool {
    if slot < 0 || slot >= 5 return false;
    level := g_career.levels[slot];
    cost := UpgradeCost(level);
    if level >= 10 || cost > g_career.balance return false;
    g_career.balance -= cost;
    g_career.levels[slot] += 1;
    SaveCareer();
    return true;
}

MaxStamina :: () -> float { return DEFAULT_PLAYER_STAMINA + 5 * cast(float)g_career.levels[1]; }
RecoveryRate :: () -> float { return 30.0 + 2 * cast(float)g_career.levels[2]; }
MaxHP :: () -> float { return DEFAULT_HEALTH * 10 + 5 * cast(float)g_career.levels[3]; }
ParryWindow :: () -> float { return SUCCESSFUL_PARRY_WINDOW_S + 0.005 * cast(float)g_career.levels[4]; }
ShotDamage :: (mask: EEntityType) -> float {
    if mask & .Enemy return DEFAULT_BULLET_DAMAGE + 0.5 * cast(float)g_career.levels[0];
    return DEFAULT_BULLET_DAMAGE;
}

SHOP_NAMES :: string.["Damage", "Stamina", "Recovery", "Health", "Parry"];
SHOP_GAINS :: string.["+0.5 per shot", "+5 stamina", "+2 stamina/s", "+5 HP", "+5 ms"];

ShopText :: (label: string, x: int, y: int, tint: Vector4) {
    w := Simp.prepare_text(g_font, label);
    Simp.draw_prepared_text(g_font, xx (x-w/2), xx y, tint);
}

ShopHit :: (x: int, y: int, halfW: int, halfH: int) -> bool {
    return abs(g_mousePosition.x - cast(float)x) <= cast(float)halfW &&
           abs(g_mousePosition.y - cast(float)y) <= cast(float)halfH;
}

DrawCareer :: () {
    cx := width/2;
    cy := height/2;
    white := Vector4.{0.94,0.97,1,1};
    gold := Vector4.{1,0.78,0.35,1};
    cyan := Vector4.{0.23,0.92,1,1};
    hover: int = -1;
    for i : 0..4 {
        if ShopHit(cx + (i-2)*248, cy, 116, 106) hover = i;
    }
    // Ignore the shot that may have coincided with player death.
    clicked := g_bankDone && (g_inputStateThisFrame & .MousePressedLeft);
    BankRun();
    if hover >= 0 && hover != g_shopHover MultiSoundPlayerPlay(*g_soundPlayer, g_augmentHoveringSfx);
    g_shopHover = hover;
    if clicked && hover >= 0 && BuyUpgrade(hover) {
        MultiSoundPlayerPlay(*g_soundPlayer, g_augmentSelectionSfx);
    }

    DrawRect(.{0,0}, .{xx width,xx height}, .{0.015,0.021,0.05,0.90});
    ShopText("GAME OVER", cx, cy+300, white);
    ShopText(tprint("Run +%     Available points  %", g_score, g_career.balance), cx, cy+244, gold);
    ShopText("PERMANENT UPGRADES", cx, cy+160, cyan);
    for i : 0..4 {
        x := cx + (i-2)*248;
        level := g_career.levels[i];
        cost := UpgradeCost(level);
        accent := GetCardColor(i%3, cast(float)g_currentTime);
        panel := Vector4.{0.055,0.075,0.135,1};
        if hover == i panel = .{0.115,0.15,0.245,1};
        DrawRect(.{xx (x-116),xx (cy-106)}, .{232,212}, panel);
        DrawRect(.{xx (x-116),xx (cy+102)}, .{232,4}, accent);
        ShopText(SHOP_NAMES[i], x, cy+54, accent);
        ShopText(tprint("Level % / 10", level), x, cy+12, white);
        ShopText(SHOP_GAINS[i], x, cy-27, white);
        if level == 10 ShopText("MAX", x, cy-78, cyan);
        else if cost <= g_career.balance ShopText(tprint("Buy   % pts", cost), x, cy-78, gold);
        else ShopText(tprint("% pts", cost), x, cy-78, .{0.67,0.70,0.79,1});
    }
    if g_saveFailed ShopText("Save failed - changes last this session", cx, cy-165, .{1,0.5,0.4,1});
    else if hover >= 0 && g_career.levels[hover] == 10 ShopText("Fully upgraded", cx, cy-165, cyan);
    else if hover >= 0 && UpgradeCost(g_career.levels[hover]) > g_career.balance {
        ShopText(tprint("Need % more points", UpgradeCost(g_career.levels[hover])-g_career.balance), cx, cy-165, white);
    }
    else ShopText("Click to buy one level. Unspent points carry over.", cx, cy-165, white);

    restart := ShopHit(cx-150, cy-245, 100, 32);
    quit := ShopHit(cx+150, cy-245, 100, 32);
    tint := white;
    if restart tint = cyan;
    ShopText("[Restart]", cx-150, cy-255, tint);
    tint = white;
    if quit tint = cyan;
    ShopText("[Quit]", cx+150, cy-255, tint);
    if clicked && restart InitGame();
    if clicked && quit g_shouldQuitGame = true;
}
