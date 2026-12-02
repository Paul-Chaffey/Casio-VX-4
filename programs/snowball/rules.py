"""rules.py - Snowball's rules for the VX-4 port.

A translation of the remake's rules core (snowball/remake/src/core, written
from docs/spec.md) into a small subset of Python, so the same source runs
here (with pyrt.py) and compiles to bytecode for the calculator:

- integers only (16-bit signed on the calculator), module-level variables,
  arrays from array()/barray()/table(), functions with parameters and locals;
- if/elif/else, while, for over range(), and/or/not, + - * // %;
- text only by key: say("ok"), never Python string operations;
- the game state is every variable named s_...: SAVE, RAM SAVE and OOPS
  copy exactly those (as the remake's GameState).
"""

from pyrt import *  # noqa: F401,F403 - the natives (the compiler ignores this line)

# ---------------------------------------------------------------- ids (spec 2.2, 4.3)
ARMOUR = 80
VISOR = 81
GLASSES = 82
GOWN = 83
BRACELET = 84
HELMET = 85
LEOTARD = 86
NECKLACE = 87
PAINT = 90
BATPAK = 91
BODY = 92
DEBTCARD = 93
CAT = 94
COFFIN = 95
CUP = 96
CYLINDERS = 97
FLUTE = 98
EXTINGUISHER = 99
PROBE = 100
FLASK = 101
REDFORM = 102
ORANGEFORM = 103
YELLOWFORM = 104
GREENFORM = 105
GUN = 106
WAND = 107
KEYS = 108
LANCE = 110
LASER = 111
MEMPAK = 112
SCREWDRIVER = 118
SHOVEL = 119
SPANNER = 120
REDTICKET = 121
GREENTICKET = 122
BOMB = 124
BUMBLE = 125
STACKER = 129
LAMP = 135
VIEWER = 136
TRAY = 137
TABLE = 138
TOOLBOX = 139
OFIRST = 80
OLAST = 139

N_MACHINE = 158
N_EYES = 162
N_BUTTON = 165
N_LEVER = 167
N_SCREEN = 169
N_DOOR = 175
N_TRAPDOOR = 176
N_COLOUR = 200
N_SCENERY = 222
N_ALL = 250
N_EXCEPT = 251
N_IT = 252

V_AGAIN = 20
V_ATTACK = 21
V_INVENTORY = 22
V_LISTEN = 23
V_WELD = 24
V_MAGIC = 25
V_QUIT = 26
V_RESTORE = 27
V_SAVE = 28
V_SCORE = 29
V_YES = 30
V_NO = 31
V_WAIT = 32
V_EXAMINE = 35
V_BLINK = 36
V_LOOK = 37
V_TAKE = 40
V_DROP = 41
V_WEAR = 42
V_THROW = 43
V_GIVE = 44
V_FILL = 45
V_EMPTY = 46
V_OPEN = 47
V_CLOSE = 48
V_EAT = 49
V_DRINK = 50
V_LIGHT = 51
V_EXTINGUISH = 52
V_PRESS = 53
V_ATTACH = 54
V_WAVE = 55
V_PLAY = 56
V_RUB = 58
V_DIG = 59
V_UNTIE = 60
V_INSERT = 61
V_TURN = 62
V_SHOOT = 63
V_PULL = 64
V_EXITS = 65
V_RAM = 66
V_OOPS = 67
V_WORDS = 68
V_CREDITS = 69
V_PICTURES = 70
V_HELP = 71

P_OFF = 7
P_UP = 8
P_ON = 12

# scoring tasks (spec 11)
T_OPENCOFFIN = 0
T_NEWCOFFIN = 1
T_REACHTOP = 2
T_CYLADDER = 3
T_COMPUTER = 4
T_VIEWER = 5
T_FILLCUP = 6
T_JANITOR = 7
T_REVIVE = 8
T_LEARNCODE = 9
T_SNOWRAIL = 10
T_SECURITY = 11
T_FLASK = 12
T_MENDDOZER = 13
T_STARTDOZER = 14
T_MASSAGE = 15
T_CLEANRAMP = 16
T_LASER = 17
T_HIJACKER = 18
T_AUTOPILOT = 19

# where an object is
K_INROOM = 0
K_CARRIED = 1
K_WORN = 2
K_INSIDE = 3
K_HIDDEN = 4
K_GONE = 5
K_NONE = 6       # not an object in play

# pending questions
Q_NONE = 0
Q_WEB = 1
Q_QUIT = 2
Q_RESTORE = 3
Q_TRILOGY = 4
Q_RR = 5

# vocabulary meaning kinds
M_VERB = 0
M_NOUN = 1
M_PREP = 2
M_THEN = 3
M_FILLER = 4
M_SCENERY = 5
M_MENTION = 6

# save slots
SLOT_STORE = 0
SLOT_RAM = 1
SLOT_OOPS = 2
SLOT_BEFORE = 3

# rotating messages: three keys each
R_SCENERY = 0
R_NEEDMORE = 1
R_REPHRASE = 2
R_JANITOR = 3
R_DUMPY = 4
R_ROBOTHEAD = 5
R_CREW = 6
R_HIJACKER = 7
R_NOTHING = 8
R_NEEDFORM = 9
R_NOTUNDERSTOOD = 10
ROTMSG = table("scenery_1", "scenery_2", "scenery_3",
               "need_more_1", "need_more_2", "need_more_3",
               "rephrase_1", "rephrase_2", "rephrase_3",
               "janitor_1", "janitor_2", "janitor_3",
               "dumpy_1", "dumpy_2", "dumpy_3",
               "bug_off", "retracts", "droids_only",
               "crew_demand_1", "crew_demand_2", "crew_demand_3",
               "hijacker_1", "hijacker_2", "hijacker_3",
               "nothing_happens_1", "nothing_happens_2", "nothing_happens_3",
               "need_form_1", "need_form_2", "need_form_3",
               "not_understood_1", "not_understood_2", "not_understood_3")

HOLEMSG = table("hole_tiny", "hole_large", "hole_deep", "hole_collapse")
MASSAGEMSG = table("massage_1", "massage_2", "massage_3", "massage_4")
FIREMSG = table("fire_1", "fire_2", "fire_3", "fire_4")
COFFINMSG = table("coffin_empty", "colonist_inside", "crew_inside")
NG_CORRIDOR = table("ng_rolling", "ng_rolling", "ng_here", "ng_advancing", "ng_clanking", "ng_quiet")
NG_ELSEWHERE = table("ng_fades", "ng_fades", "ng_pauses", "ng_loud", "ng_quiet_outside", "ng_faint")

# the robot's loop (spec 9.2)
ROBOT_ROOM = table(83, 79, 80, 81, 82, 81, 80, 78, 100, 78, 77, 79)
ROBOT_ARRIVE = table("_robot_cyladder", "_robot_top_of_cyladder", "_dir_s", "_robot_ramp_above",
                     "_dir_w", "_dir_e", "_robot_ramp_below", "_dir_e", "_robot_ramp_above",
                     "_robot_ramp_below", "_dir_n", "_dir_e")
ROBOT_LEAVE = table("_robot_carried_up", "_dir_n", "_dir_d", "_dir_e", "_dir_w", "_robot_up_the_ramp",
                    "_dir_w", "_dir_d", "_robot_up_the_ramp", "_dir_e", "_dir_w", "_robot_carried_down")
ROBOT_STEPS = 12

# compass directions in circular order, for relative movement (verb numbers)
CIRCLE = table(1, 2, 3, 5, 4, 6, 7, 8)

# console menus (spec 9.8): items > 0 a submenu, < 0 a leaf (-1 based), 0 unused
MENU_TEXT = table(0, "menu_main", "menu_info", "menu_desk", "menu_maps", "menu_intray", "menu_outtray")
MENU_FIRST = table(0, 0, 6, 11, 16, 21, 25)
MENU_COUNT = table(0, 6, 5, 5, 5, 4, 2)
MENU_ITEMS = table(-1, 2, 3, -2, 4, 1,
                   -3, -4, -5, -6, 1,
                   5, 6, -7, -8, 1,
                   -9, -10, -11, -12, 1,
                   -13, -14, -15, 1,
                   -16, 1)
LEAVES = table("info_instructions", "info_library", "info_damage", "info_flight", "info_droids",
               "info_passengers", "info_files", "info_diary", "info_overview", "info_freezers",
               "info_accommodation", "info_engine", "info_flightquery", "info_beta", "info_help",
               "info_send")

# room lists
SCENERY_PLAIN = table(63, 79, 81, 83, 91, 97, 102, 103, 104, 105, 108, 132, 136)
TRAPDOOR_ROOMS = table(51, 60, 62, 63, 73, 74)
MACHINE_ROOMS = table(91, 178)
LIGHTS_ROOMS = table(63, 71, 72, 108)
EASY_BUTTON_ROOMS = table(37, 46, 55, 66, 75, 76, 107, 110, 112, 160, 161)
SMOOTH_DOOR_ROOMS = table(37, 46, 55, 66, 75, 76, 100, 107, 108, 110, 112, 152, 153, 154, 155, 156, 157,
                          158, 159, 161)
PRESS_DOOR_ROOMS = table(75, 76, 107, 110, 112, 160, 161)
INSERT_TRY = table(LAMP, VIEWER, TOOLBOX, TABLE, TRAY)

# ---------------------------------------------------------------- the game state (GameState)
s_pr = 174       # player position: room, a, b
s_pa = 2
s_pb = 9
s_level = 9
s_station = 26
s_lk = barray(60, 80)     # each object's location: kind, room, a, b, container
s_lr = barray(60, 80)
s_la = barray(60, 80)
s_lb = barray(60, 80)
s_lc = barray(60, 80)
s_tasks = barray(20)
s_leverpulled = 0
s_oncoffin = 0
s_carrylimit = 4
s_air = 500
s_suffocation = 0
s_massages = 0
s_floatturns = 0
s_digdepth = 0
s_wallbumps = 0
s_lastdir = 0
s_prevroom = 0
s_dooropen = 0
s_hologramoff = 0
s_airlock = 0
s_playercoffin = 0
s_keypadcode = 0
s_keypaddigits = 0
s_prod_out = 0
s_prod_r = 0
s_prod_a = 0
s_prod_b = 0
s_prod_num = 0
s_coffinnumber = 0
s_coffinlid = 0
s_coffincontent = 0
s_ngcounter = 0
s_randomsdrawn = 0
s_crew_r = 0
s_crew_a = 0
s_crew_b = 0
s_crewnumber = 0
s_habcode = 0
s_neededpart = 0
s_crewrevived = 0
s_robotstep = 0
s_janitor = 0
s_authorisation = REDFORM
s_redcredit = 0
s_greencredit = 0
s_securitycode = 0
s_securitydigits = 0
s_consolemenu = 0
s_consoleitem = 0
s_toolboxopen = 0
s_lamplit = 0
s_cupfull = 0
s_cellpulls = 0
s_hopperroom = 161
s_dozer = 0
s_waldroidgone = 0
s_rampclean = 0
s_laseroff = 0
s_butlermet = 0
s_fire = 0
s_probefound = 0
s_lastobject = 0
s_rotation = barray(11)
s_dead = 0
s_won = 0
s_question = Q_NONE
# the last complete command, for AGAIN
s_lc_has = 0
s_lc_verb = 0
s_lc_prep = 0
s_lc_obj = barray(32)
s_lc_nobj = 0
s_lc_second = 0
s_lc_all = 0
s_lc_exc = barray(32)
s_lc_nexc = 0
s_lc_colour = -1
s_lc_reply = 0
s_lc_verb2 = 0

# ---------------------------------------------------------------- working variables (not saved)
c_verb = 0           # the command being run (Command)
c_prep = 0
c_obj = barray(32)
c_nobj = 0
c_second = 0
c_all = 0
c_exc = barray(32)
c_nexc = 0
c_colour = -1
c_reply = 0
c_verb2 = 0
g_handled = 0        # resolve_noun: the parser already replied
tgt = barray(64)     # run_command's targets ("all" can find up to 60)
lst = barray(64)     # items of a list being printed
lsx = barray(64)     # their suffixes (exits: door state)
tok_s = barray(64)   # the input's words: start, length
tok_l = barray(64)
cmd_b = barray(32)   # commands on the line: first and end word
cmd_e = barray(32)


def reset_state():
    """The start state (GameState{}): every s_ variable 0 except these."""
    global s_pr, s_pa, s_pb, s_level, s_station, s_carrylimit, s_air, s_authorisation, s_hopperroom
    global s_lc_colour
    clear_state()
    s_pr = 174
    s_pa = 2
    s_pb = 9
    s_level = 9
    s_station = 26
    s_carrylimit = 4
    s_air = 500
    s_authorisation = REDFORM
    s_hopperroom = 161
    s_lc_colour = -1
    for o in range(OFIRST, OLAST + 1):
        setloc(o, K_NONE, 0, 0, 0, 0)


# ---------------------------------------------------------------- small helpers

def inlist(v, t):
    for i in range(len(t)):
        if t[i] == v:
            return 1
    return 0


def minimum(a, b):
    if a < b:
        return a
    return b


def isspace(c):
    return c == 32 or c == 9


def complete(t):
    s_tasks[t] = 1


def score():
    n = 0
    for i in range(20):
        if s_tasks[i]:
            n = n + 50
    return n


def finished():
    return s_dead or s_won


def prompt():
    if s_question == Q_NONE:
        return "what_now"
    return 0


def rotate(base):
    n = s_rotation[base] % 3 + 1
    s_rotation[base] = n
    say(ROTMSG[base * 3 + n - 1])


def sayobj(key, o):
    arg_clear()
    arg_name(o)
    sayf(key)


def arg_name(o):
    if objdef(o):
        arg_text(objname(o))
    else:
        arg_text("_it")


def arg_namesfx(o):
    arg_name(o)
    if o == CUP and s_cupfull:
        arg_text("full_of_liquid")
    if o == TOOLBOX and not s_toolboxopen:
        arg_text("tight_shut")
    if o == LAMP and s_lamplit:
        arg_text("shining")


def arg_list(n, mode):
    """lst[0..n): "a, b and c". mode 0 names, 1 names with suffixes, 2 exits."""
    for i in range(n):
        if i > 0:
            if i == n - 1:
                arg_text("_and")
            else:
                arg_text("_comma")
        if mode == 0:
            arg_name(lst[i])
        elif mode == 1:
            arg_namesfx(lst[i])
        else:
            arg_text(dirname(lst[i]))
            if lsx[i] == 1:
                arg_text("through_door")
            elif lsx[i] == 2:
                arg_text("through_open_door")


# ---------------------------------------------------------------- objects

def kind(o):
    if o < OFIRST or o > OLAST:
        return K_NONE
    return s_lk[o]


def setloc(o, k, r, a, b, c):
    s_lk[o] = k
    s_lr[o] = r
    s_la[o] = a
    s_lb[o] = b
    s_lc[o] = c


def inmap(o):
    return kind(o) != K_NONE


def carried(o):
    return kind(o) == K_CARRIED


def worn(o):
    return kind(o) == K_WORN


def held(o):
    return carried(o) or worn(o)


def at_player(o):
    return s_lr[o] == s_pr and s_la[o] == s_pa and s_lb[o] == s_pb


def here(o):
    k = kind(o)
    if k == K_INROOM:
        return at_player(o)
    if k == K_INSIDE:
        c = s_lc[o]
        if c == BODY:
            return 0
        if c == TOOLBOX and not s_toolboxopen:
            return 0
        return here(c) or held(c)
    return 0


def reachable(o):
    return here(o) or held(o)


def inside(o, c):
    return kind(o) == K_INSIDE and s_lc[o] == c


def carried_count():
    n = 0
    for o in range(OFIRST, OLAST + 1):
        if s_lk[o] == K_CARRIED:
            n = n + 1
    return n


def place(o, r, a, b):
    global s_lamplit
    if o == BATPAK and inside(BATPAK, LAMP):
        s_lamplit = 0
    setloc(o, K_INROOM, r, a, b, 0)


def place_here(o):
    place(o, s_pr, s_pa, s_pb)


def carry(o):
    global s_lamplit
    if o == BATPAK and inside(BATPAK, LAMP):
        s_lamplit = 0
    setloc(o, K_CARRIED, 0, 0, 0, 0)


def destroy(o):
    setloc(o, K_GONE, 0, 0, 0, 0)


def must_hold(o):
    if o > OLAST or o == 0:
        say("silly")
        return 0
    if not held(o):
        sayobj("dont_have", o)
        return 0
    return 1


def wearing_suit():
    return worn(HELMET) and worn(LEOTARD)


def in_vacuum():
    r = s_pr
    if r >= 49 and r <= 113:
        return 0
    if r >= 136 and r <= 150:
        return 0
    if r == 151:
        return 0
    if r >= 159:
        return 0
    if r >= 152 and r <= 158:
        if s_airlock == 0 or r == 153 or r == 158:
            return 0
        if s_airlock == 205:
            return 0
        return s_prevroom < 111
    return 1


def has_air():
    return not in_vacuum()


def can_see():
    r = s_pr
    if r >= 36 and not (r == 174 and not s_leverpulled):
        return 1
    return s_lamplit and reachable(LAMP)


# ---------------------------------------------------------------- start, questions, death

def restart():
    global s_playercoffin, s_question
    reset_state()
    for o in range(OFIRST, OLAST + 1):
        if objdef(o):
            k = objstart_kind(o)
            v = objstart_val(o)
            if k == K_INROOM:
                setloc(o, K_INROOM, v, 0, 0, 0)
            elif k == K_INSIDE:
                setloc(o, K_INSIDE, 0, 0, 0, v)
            else:
                setloc(o, k, 0, 0, 0, 0)
    setloc(COFFIN, K_HIDDEN, 0, 0, 0, 0)          # spec 2.3
    s_lr[TOOLBOX] = 65                           # the pit of disk 2
    s_la[TOOLBOX] = 2
    s_lb[TOOLBOX] = 0
    r = random()
    if pin(0) >= 0:
        r = pin(0)
    s_playercoffin = r
    s_question = Q_NONE
    say("welcome")
    describe()
    turn_events(0)       # the opening is followed by one round of events


def resume():
    """Back in the game after leaving it: describe the room again (no turn passes)."""
    describe()


def input_line():
    if s_question != Q_NONE:
        answer_question()
    elif not finished():
        run_line()


def die():
    global s_dead, s_question
    say("dead")
    arg_clear()
    arg_num(score())
    sayf("score")
    say("restart_or_restore")
    s_dead = 1
    s_question = Q_RR


def win():
    global s_won, s_question
    say("you_won")
    complete(T_AUTOPILOT)
    arg_clear()
    arg_num(score())
    sayf("score")
    say("save_for_trilogy")
    s_won = 1
    s_question = Q_TRILOGY


def restore_from(slot, missing):
    global s_question
    if not load_state(slot):
        say(missing)
        return
    s_question = Q_NONE
    describe()


def answer_question():
    global s_question
    n = linelen()
    i = 0
    while i < n and isspace(ch(i)):
        i = i + 1
    start = i
    while i < n and not isspace(ch(i)):
        i = i + 1
    yes = 0
    no = 0
    restartw = 0
    restorew = 0
    m = 0
    if i > start:
        m = lookup(start, i - start)
    if m:
        for j in range(nmean(m)):
            if mkind(m, j) == M_VERB:
                v = mval(m, j)
                if v == V_YES:
                    yes = 1
                if v == V_NO:
                    no = 1
                if v == V_QUIT:
                    restartw = 1
                if v == V_RESTORE:
                    restorew = 1
    q = s_question
    if q == Q_RR:
        if restartw:
            restart()
        elif restorew:
            if store_ok() and load_state(SLOT_STORE):
                s_question = Q_NONE
                describe()
            else:
                say("no_saved_game")
                say("restart_or_restore")
        else:
            say("restart_or_restore")
        return
    if not yes and not no:
        say("answer_yes_no")
        return
    s_question = Q_NONE
    if q == Q_WEB:
        if yes:
            enter_room(23, 0, 0)
        turn_events(V_YES)
    elif q == Q_QUIT:
        if yes:
            say("play_again")
            restart()
        else:
            say("didnt_mean")
            turn_events(V_NO)
    elif q == Q_RESTORE:
        if yes:
            if store_ok():
                restore_from(SLOT_STORE, "no_saved_game")
            else:
                say("no_saved_game")
        else:
            say("didnt_mean")
            turn_events(V_NO)
    elif q == Q_TRILOGY:
        if yes:
            if store_ok():
                save_state(SLOT_STORE)
                say("ok")
            else:
                say("facility_missing")
            say("save_for_trilogy")
            s_question = Q_TRILOGY
        else:
            say("restart_or_restore")
            s_question = Q_RR


# ---------------------------------------------------------------- the line and its commands

def run_line():
    n = split_commands()
    for ci in range(n):
        if not parse_command(cmd_b[ci], cmd_e[ci]):
            return
        if c_verb == 0:
            continue
        run_command()
        if s_question != Q_NONE or finished():
            return


def split_commands():
    """Words into tok_s/tok_l; commands (split at , . and "then") into cmd_b/cmd_e."""
    n = linelen()
    nt = 0
    nc = 0
    first = 0
    i = 0
    while i <= n:
        c = ch(i)
        if i < n and isword(c):
            ws = i
            while i < n and isword(ch(i)):
                i = i + 1
            m = lookup(ws, i - ws)
            then = 0
            if m:
                for j in range(nmean(m)):
                    if mkind(m, j) == M_THEN:
                        then = 1
            if then:
                if nt > first and nc < 32:
                    cmd_b[nc] = first
                    cmd_e[nc] = nt
                    nc = nc + 1
                first = nt
            elif nt < 64 and ws < 256:
                tok_s[nt] = ws
                tok_l[nt] = i - ws
                nt = nt + 1
            continue
        if i == n or c == 44 or c == 46:      # end, ',' or '.'
            if nt > first and nc < 32:
                cmd_b[nc] = first
                cmd_e[nc] = nt
                nc = nc + 1
            first = nt
        i = i + 1
    if nc == 0:
        cmd_b[0] = 0
        cmd_e[0] = 0
        nc = 1
    return nc


def tlookup(t):
    return lookup(tok_s[t], minimum(tok_l[t], 31))


def say_word(key, t):
    arg_clear()
    arg_word(tok_s[t], minimum(tok_l[t], 31))
    sayf(key)


def has(m, k):
    for i in range(nmean(m)):
        if mkind(m, i) == k:
            return 1
    return 0


def first_of(m, k):
    for i in range(nmean(m)):
        if mkind(m, i) == k:
            return mval(m, i)
    return 0


def only_filler(m):
    n = nmean(m)
    if n == 0:
        return 0
    for i in range(n):
        if mkind(m, i) != M_FILLER:
            return 0
    return 1


def clear_cmd():
    global c_verb, c_prep, c_nobj, c_second, c_all, c_nexc, c_colour, c_reply, c_verb2
    c_verb = 0
    c_prep = 0
    c_nobj = 0
    c_second = 0
    c_all = 0
    c_nexc = 0
    c_colour = -1
    c_reply = 0
    c_verb2 = 0


def save_last():
    global s_lc_has, s_lc_verb, s_lc_prep, s_lc_nobj, s_lc_second, s_lc_all, s_lc_nexc
    global s_lc_colour, s_lc_reply, s_lc_verb2
    s_lc_has = 1
    s_lc_verb = c_verb
    s_lc_prep = c_prep
    s_lc_nobj = c_nobj
    for i in range(c_nobj):
        s_lc_obj[i] = c_obj[i]
    s_lc_second = c_second
    s_lc_all = c_all
    s_lc_nexc = c_nexc
    for i in range(c_nexc):
        s_lc_exc[i] = c_exc[i]
    s_lc_colour = c_colour
    s_lc_reply = c_reply
    s_lc_verb2 = c_verb2


def load_last():
    global c_verb, c_prep, c_nobj, c_second, c_all, c_nexc, c_colour, c_reply, c_verb2
    c_verb = s_lc_verb
    c_prep = s_lc_prep
    c_nobj = s_lc_nobj
    for i in range(c_nobj):
        c_obj[i] = s_lc_obj[i]
    c_second = s_lc_second
    c_all = s_lc_all
    c_nexc = s_lc_nexc
    for i in range(c_nexc):
        c_exc[i] = s_lc_exc[i]
    c_colour = s_lc_colour
    c_reply = s_lc_reply
    c_verb2 = s_lc_verb2


def first_object(m, mode):
    """The first object meaning of m that is held (0), here (1) or either (2)."""
    for i in range(nmean(m)):
        if mkind(m, i) == M_NOUN:
            n = mval(m, i)
            if n >= OFIRST and n <= OLAST:
                if mode == 0 and held(n):
                    return n
                if mode == 1 and here(n):
                    return n
                if mode == 2 and (here(n) or held(n)):
                    return n
    return 0


def resolve_noun(m, t, verbno):
    """Spec 4.2 step 5. Returns the noun, 0 to skip, -1 when it replied (parse fails)."""
    global g_handled
    g_handled = 0
    for i in range(nmean(m)):
        if mkind(m, i) == M_NOUN:
            n = mval(m, i)
            if n == N_ALL or n == N_EXCEPT or n == N_IT:
                return n
    o = 0
    if verbno == V_DROP or verbno == V_THROW or verbno == V_GIVE:
        o = first_object(m, 0)
        if not o:
            o = first_object(m, 1)
    elif verbno == V_TAKE:
        o = first_object(m, 1)
        if not o:
            o = first_object(m, 0)
    else:
        o = first_object(m, 2)
    if o:
        return o
    room = s_pr
    for i in range(nmean(m)):
        if mkind(m, i) == M_NOUN:
            n = mval(m, i)
            if n >= N_COLOUR and n <= N_COLOUR + 9:
                return n
            if n == N_BUTTON:
                return n
            if n == N_TRAPDOOR and inlist(room, TRAPDOOR_ROOMS):
                return n
            if n == N_MACHINE and inlist(room, MACHINE_ROOMS):
                return n
    for i in range(nmean(m)):
        if mkind(m, i) == M_SCENERY and mscen(m, i, room):
            if verbno == V_EXAMINE:
                if inlist(room, SCENERY_PLAIN):
                    say("cant_say_more")
                else:
                    rotate(R_SCENERY)
                g_handled = 1
                return 0
            return N_SCENERY
    for i in range(nmean(m)):
        if mkind(m, i) == M_NOUN:
            return mval(m, i)
    if only_filler(m):
        return 0
    say_word("no_mention", t)
    return -1


def colourise(n, c):
    if n >= REDFORM and n <= GREENFORM and c >= 2 and c <= 5:
        return REDFORM + c - 2
    if n == REDTICKET or n == GREENTICKET:
        if c == 2:
            return REDTICKET
        if c == 5:
            return GREENTICKET
    if n == N_BUTTON:
        return N_COLOUR + c
    return n


def parse_command(b, e):
    """Spec 4.2. 0 = it failed and replied (the rest of the line is dropped)."""
    global c_verb, c_prep, c_nobj, c_second, c_all, c_nexc, c_colour, c_reply, c_verb2, s_lastobject
    clear_cmd()
    i = b
    while i < e:
        m = tlookup(i)
        if not m:
            say_word("dont_need_word", i)
            return 0
        if has(m, M_VERB):
            c_verb = first_of(m, M_VERB)
            i = i + 1
            break
        if only_filler(m):
            i = i + 1
            continue
        say_word("dont_understand_word", i)
        return 0
    if c_verb == 0:
        return 1
    if c_verb == V_AGAIN:
        if not s_lc_has:
            say("dont_understand")
            return 0
        load_last()
        return 1
    if c_verb >= 1 and c_verb <= 8:
        return 1

    exceptmode = 0
    while i < e:
        t = i
        i = i + 1
        m = tlookup(t)
        if not m:
            say_word("dont_need_word", t)
            return 0
        if only_filler(m):
            continue
        if has(m, M_PREP):
            if c_verb == V_LOOK:          # "look at/in/under X" = examine X
                c_verb = V_EXAMINE
                continue
            if c_prep:
                say_word("dont_understand_word", t)
                return 0
            c_prep = first_of(m, M_PREP)
            continue
        if not has(m, M_NOUN) and not has(m, M_SCENERY) and has(m, M_VERB):
            if not c_verb2:
                c_verb2 = first_of(m, M_VERB)     # e.g. "ram save"
            continue
        if not has(m, M_NOUN) and not has(m, M_SCENERY) and not has(m, M_MENTION):
            continue
        n = resolve_noun(m, t, c_verb)
        if n < 0:
            return 0
        if g_handled:
            c_reply = 1
            return 1
        if n == 0:
            continue
        if n == N_IT:
            if not s_lastobject:
                say("it_unclear")
                return 0
            n = s_lastobject
        if n == N_ALL:
            c_all = 1
            continue
        if n == N_EXCEPT:
            exceptmode = 1
            continue
        if n >= N_COLOUR and n <= N_COLOUR + 9:
            c_colour = n - N_COLOUR
            continue
        if n >= OFIRST and n <= OLAST:
            s_lastobject = n
        if exceptmode:
            if c_nexc < 32:
                c_exc[c_nexc] = n
                c_nexc = c_nexc + 1
        elif c_prep:
            if c_second:
                say("dont_understand")
                return 0
            c_second = n
        else:
            dup = 0
            for j in range(c_nobj):
                if c_obj[j] == n:
                    dup = 1
            if not dup and c_nobj < 32:
                c_obj[c_nobj] = n
                c_nobj = c_nobj + 1

    # colour adjectives (spec 4.2 step 5)
    if c_colour >= 0:
        for j in range(c_nobj):
            c_obj[j] = colourise(c_obj[j], c_colour)
        if c_second:
            c_second = colourise(c_second, c_colour)
        if c_nobj == 0:
            c_obj[0] = N_COLOUR + c_colour
            c_nobj = 1
        for j in range(c_nobj):
            if c_obj[j] >= OFIRST and c_obj[j] <= OLAST:
                s_lastobject = c_obj[j]

    # verb adjustments (spec 4.2 step 6)
    room = s_pr
    geton = c_verb == V_TAKE and c_prep == P_ON and c_nobj == 0
    getupoff = c_verb == V_TAKE and (c_prep == P_UP or c_prep == P_OFF) and c_nobj == 0
    if room == 81 or room == 175:
        if c_verb == 11 or geton:
            c_verb = 10
        elif c_verb == 12 or getupoff:
            c_verb = 9
    elif room == 73:
        if c_verb == 11 or geton:
            c_verb = 9
        elif getupoff:
            c_verb = 10
    if c_verb == V_INSERT and c_prep == P_ON and c_second == 0 and c_nobj > 0:
        c_verb = V_WEAR
    if c_verb == V_PRESS and c_nobj == 0:
        c_obj[0] = N_BUTTON
        c_nobj = 1

    # a missing object (spec 4.2 step 7)
    needs = c_verb >= V_TAKE and c_verb <= V_PULL and c_verb != V_DIG
    if needs and c_nobj == 0 and not c_all:
        if c_prep:
            rotate(R_REPHRASE)
        else:
            rotate(R_NEEDMORE)
        c_reply = 1
    return 1


def run_command():
    if c_verb != V_AGAIN:
        save_last()
    n = c_nobj
    for i in range(n):
        tgt[i] = c_obj[i]
    many = c_all or n > 1
    if c_all:
        n = 0
        o = OLAST
        while o >= OFIRST:
            if o != COFFIN and objdef(o):
                excluded = 0
                for j in range(c_nexc):
                    if c_exc[j] == o:
                        excluded = 1
                if not excluded:
                    loose = kind(o) == K_INROOM and at_player(o)
                    if c_verb == V_TAKE:
                        ok = loose
                    elif c_verb == V_DROP or c_verb == V_THROW:
                        ok = held(o)
                    else:
                        ok = loose or held(o)
                    if ok:
                        tgt[n] = o
                        n = n + 1
            o = o - 1
        if n == 0:
            say("nothing_around")
            turn_events(c_verb)
            return
    if n == 0:
        tgt[0] = 0
        n = 1
    for k in range(n):
        o = tgt[k]
        if many and o:
            arg_clear()
            arg_name(o)
            prefixf("item_prefix")
        do_verb(o)
        endline()
        if s_question != Q_NONE or finished():
            return
        # in the coffin before the lever is pulled the lever may be noticed (spec 5)
        if s_pr == 174 and not s_leverpulled and c_verb != V_EXAMINE and random() <= 80:
            say("notice_lever")
        turn_events(c_verb)
        if s_question != Q_NONE or finished():
            return


# ---------------------------------------------------------------- turn events (spec 5)

def turn_events(verbno):
    global s_consolemenu, s_consoleitem, s_air, s_suffocation, s_waldroidgone, s_massages
    global s_carrylimit, s_floatturns, s_pr, s_fire
    again = 1
    while again and not finished():
        again = 0
        # surroundings: the console screen
        if s_pr == 179 and worn(VISOR):
            if s_consolemenu == 0:
                say("screen_lights")
                s_consolemenu = 1
                s_consoleitem = 0
        elif s_consolemenu != 0:
            say("screen_fades")
            s_consolemenu = 0
            s_consoleitem = 0
        # air
        breathe = has_air()
        suit = wearing_suit()
        if suit and s_air > 0:
            s_air = s_air - 1
            breathe = 1
            if s_air <= 30 and s_air > 0:
                say("air_low")
        elif suit:
            breathe = 0
        if not breathe:
            say("no_air")
            s_suffocation = s_suffocation + 1
            if s_suffocation > 4:
                die()
                return
        else:
            s_suffocation = 0
        # paint in a vacuum
        if in_vacuum() and reachable(PAINT):
            say("paint_explodes")
            destroy(PAINT)
            if s_pr == 114 and not s_waldroidgone:
                say("paint_blinds")
                s_waldroidgone = 1
                again = 1
                continue
        # the massage couch
        if s_pr == 175 and verbno >= 20:
            s_massages = s_massages + 1
            complete(T_MASSAGE)
            add("massage")
            add(MASSAGEMSG[minimum(s_massages, 4) - 1])
            endline()
            if s_massages == 1:
                s_carrylimit = 8
            else:
                s_carrylimit = 4
            if s_massages >= 4:
                die()
                return
        robot()
        # floating in space
        r = s_pr
        if r >= 23 and r <= 25:
            s_floatturns = s_floatturns + 1
            if s_floatturns >= 2:
                s_floatturns = 0
                say("float_down")
                if r == 25:
                    die()
                    return
                s_pr = r + 1
                describe()
                again = 1
                continue
        nightingale()
        if finished():
            return
        if room_event() == "coffin_held":
            rotate(R_CREW)
        if s_fire > 0:
            s_fire = s_fire + 1
            if s_fire == 5:
                say("fire_overwhelms")
                die()
                return
        if room_event() == "hijacker_here":
            rotate(R_HIJACKER)


# ---------------------------------------------------------------- descriptions and characters

def room_event():
    r = s_pr
    if s_crewrevived and not s_tasks[T_LEARNCODE] and here(COFFIN):
        return "coffin_held"
    if (r == 120 or r == 123) and not s_rampclean:
        return "ramp_slime"
    if r == 114 and not s_waldroidgone:
        return "waldroid"
    if r == 151:
        if s_fire == 0:
            return "hijacker_here"
        if s_fire >= 1 and s_fire <= 4:
            return FIREMSG[s_fire - 1]
    if r == 28:
        if s_dozer == 0:
            return "dozer_broken"
        if s_dozer == 1:
            return "dozer_mended"
    return 0


def describe():
    if not can_see():
        say("dark")
        return
    r = s_pr
    if not roomexists(r):
        return
    endline()
    if s_oncoffin:
        add("standing_on_coffin")
    else:
        arg_clear()
        if s_hologramoff and hasreal(r):
            arg_text(roomreal(r))
        else:
            arg_text(roomtext(r))
        addf("you_are")
    # visible exits (spec 10), in direction order
    n = 0
    p = exits_begin(r)
    e = exits_end(r)
    while p < e:
        d = ex_dir(p)
        to = ex_to(p)
        door = ex_door(p)
        hidden = ex_hidden(p)
        p = p + 2
        if hidden:
            continue
        if r == 73 and d == 9 and s_level == 9:
            continue
        lst[n] = d
        lsx[n] = 0
        if door:
            opened = s_dooropen
            if s_airlock == 205:
                opened = to == s_prevroom
            if s_airlock == 204:
                opened = to != s_prevroom
            if opened:
                lsx[n] = 2
            else:
                lsx[n] = 1
        n = n + 1
    if n == 1:
        add("_dotsp")
        add("only_exit")
        arg_clear()
        arg_list(1, 2)
        add_arg()
    elif n > 1:
        add("_dotsp")
        add("exits_lead")
        arg_clear()
        arg_list(n, 2)
        add_arg()
    if r == 178 and s_cellpulls >= 2:
        add("gap_west")
    add("_dot")
    endline()
    # objects here, in id order
    n = 0
    for o in range(OFIRST, OLAST + 1):
        if s_lr[o] == s_pr and s_lk[o] == K_INROOM and s_la[o] == s_pa and s_lb[o] == s_pb:
            lst[n] = o
            n = n + 1
    if n:
        arg_clear()
        arg_list(n, 1)
        sayf("you_can_see")
    if r == 97:
        if s_janitor == 0:
            say("janitor_slumped")
            rotate(R_JANITOR)
        elif s_janitor == 2:
            say("janitor_dead")
    if ROBOT_ROOM[s_robotstep] == r:
        add("dumpy_droid")
        if random() <= 100:
            k = s_rotation[R_DUMPY] % 3 + 1
            s_rotation[R_DUMPY] = k
            add(ROTMSG[R_DUMPY * 3 + k - 1])
        add("_dot")
        endline()
    if r == 79 and s_robotstep == 0:
        say("cyladder_hole")
    if s_hopperroom == r:
        say("hopper_here")
    ev = room_event()
    if ev:
        say(ev)


def robot():
    global s_robotstep
    if ROBOT_ROOM[s_robotstep] == s_pr:
        arg_clear()
        arg_text(ROBOT_LEAVE[s_robotstep])
        sayf("robot_leaves")
    s_robotstep = (s_robotstep + 1) % ROBOT_STEPS
    if ROBOT_ROOM[s_robotstep] == s_pr:
        arg_clear()
        arg_text(ROBOT_ARRIVE[s_robotstep])
        sayf("robot_arrives")


def nightingale():
    global s_ngcounter
    r = s_pr
    freezer = r == 63 or (r >= 66 and r <= 74)
    s_ngcounter = s_ngcounter - 1
    if not freezer or s_ngcounter <= 0:
        s_ngcounter = 16
        return
    if s_ngcounter > 5:
        return
    n = s_ngcounter
    if r == 66 or (r >= 68 and r <= 70):
        say(NG_CORRIDOR[n])
        if n == 2:
            die()
    else:
        say(NG_ELSEWHERE[n])
        if n == 2 and (r == 67 or s_dooropen or ((r == 71 or r == 73) and s_level == 9)):
            say("ng_enters")
            die()


def draw_randoms():
    global s_randomsdrawn, s_crew_r, s_crew_a, s_crew_b, s_crewnumber, s_habcode, s_neededpart
    s_randomsdrawn = 1
    complete(T_REACHTOP)
    disk = random() % 10
    if pin(1) >= 0:
        disk = pin(1)
    poslevel = 2 * (random() % 50) + 1
    if pin(2) >= 0:
        poslevel = pin(2)
    s_crew_r = 74
    s_crew_a = disk
    s_crew_b = poslevel
    s_crewnumber = random()
    if pin(3) >= 0:
        s_crewnumber = pin(3)
    s_habcode = random()
    if pin(4) >= 0:
        s_habcode = pin(4)
    s_neededpart = BUMBLE + random() % 4
    if pin(5) >= 0:
        s_neededpart = pin(5)


# ---------------------------------------------------------------- movement (spec 8)

def circle_index(dv):
    for i in range(8):
        if CIRCLE[i] == dv:
            return i
    return 0


def move(dv):
    global s_oncoffin, s_level, s_keypadcode, s_hopperroom, s_dozer, s_lastdir
    save_state(SLOT_BEFORE)
    if dv == 15:
        dv = 10                       # jump = down
    if dv >= 16 and dv <= 19:         # backwards, forwards, left, right
        base = 0
        if s_lastdir >= 1 and s_lastdir <= 8:
            base = circle_index(s_lastdir)
        turn = 2
        if dv == 16:
            turn = 4
        elif dv == 17:
            turn = 0
        elif dv == 18:
            turn = 6
        dv = CIRCLE[(base + turn) % 8]
    if dv == 13:                      # across
        no_exit(dv)
        return
    # standing on / stepping off the coffin
    if dv == 9 and here(COFFIN) and not s_oncoffin:
        s_oncoffin = 1
        describe()
        return
    if dv == 10 and s_oncoffin:
        s_oncoffin = 0
        describe()
        return
    d = dv - 1
    r = s_pr
    to = exit_to(r, d)
    door = exit_door(r, d)
    if r == 73 and d == 9 and s_level == 9:
        to = 0
    if r == 38 and d == 9:
        to = s_station
        door = 0
    if r == 159 and d == 11:
        to = s_hopperroom
        door = 0
    if to == 0:
        no_exit(dv)
        return
    # doors (spec 8.1, 8.4)
    if door:
        allowed = s_dooropen
        if not allowed and s_airlock == 205:
            allowed = to == s_prevroom
        if not allowed and s_airlock == 204:
            allowed = to != s_prevroom
        if not allowed:
            say("bump_door")
            return
        say("door_closes")
    ta = s_pa
    tb = s_pb
    fr = r
    # the freezer corridor ring (spec 8.2)
    if fr == 68 and to == 70:
        tb = tb + 10
    if fr == 70 and to == 68:
        if tb >= 10:
            tb = tb - 10
        else:
            to = 66
    if fr == 69 and to == 68 and tb >= 90:
        to = 66
    if fr == 66 and to == 69:
        tb = tb + 90
    # elevator, hub tube (spec 8.3)
    if fr == 63 and to == 66 and s_level == 0:
        to = 55
    if fr == 52 and to == 53:
        if ta > 8:
            no_exit(dv)
            return
        ta = ta + 1
    if fr == 53 and to == 52:
        if ta > 0:
            ta = ta - 1
        else:
            to = 153
    # mortuary trapdoors
    if (fr == 73 or fr == 74) and (d == 8 or d == 9):
        if d == 8:
            if not s_oncoffin:
                say("trapdoor_too_high")
                return
            if s_level <= 1:
                no_exit(dv)
                return
            s_level = s_level - 1
            tb = tb - 1
        else:
            if s_level >= 9:
                no_exit(dv)
                return
            s_level = s_level + 1
            tb = tb + 1
        say("scramble")
    # special moves (spec 8.5)
    if fr == 174:
        if not s_leverpulled:
            no_exit(dv)
            return
        say("coffin_slides_away")
        s_keypadcode = s_playercoffin      # the mortuary lights now show your coffin
    if fr == 178 and s_cellpulls < 2:
        no_exit(dv)
        return
    if fr == 91 and to == 97:
        say("garbage_chute")
    if fr == 78 and to == 100:
        say("robot_head")
        if not worn(NECKLACE):
            k = s_rotation[R_ROBOTHEAD] % 3 + 1
            s_rotation[R_ROBOTHEAD] = k
            say(ROTMSG[R_ROBOTHEAD * 3 + k - 1])
            return
        say("greetings")
    if fr == 79 and to == 83:
        if worn(NECKLACE):
            say("carried_down")
        elif s_robotstep == 0:            # step 1: the robot is down at 83
            say("fall_through")
            complete(T_CYLADDER)
        else:
            say("cyladder_rejects")
            return
    if fr == 83 and to == 79:
        say("carried_up")
    if to == 115 and fr == 114 and not s_waldroidgone:
        say("robot_blocks")
        return
    if to == 124 and not s_rampclean:
        say("slip_fall")
        die()
        return
    if to == 130 and not s_laseroff:
        say("laser_blast")
        die()
        return
    if to == 132 and s_fire >= 0:
        say("petrol_engulfs")
        die()
        return
    if to == 159:
        if s_hopperroom != fr:
            no_exit(dv)
            return
        say("hopper_ride")
        if s_hopperroom == 160:
            s_hopperroom = 161
        else:
            s_hopperroom = 160
    if fr == 47 and to == 28 and s_dozer >= 2:
        say("dozer_lumbers")
        s_dozer = 3
    s_lastdir = dv
    copy_slot(SLOT_BEFORE, SLOT_OOPS)      # OOPS returns to just before this room change
    enter_room(to, ta, tb)


def enter_room(tr, ta, tb):
    global s_station, s_prevroom, s_pr, s_pa, s_pb, s_dooropen, s_airlock, s_hologramoff, s_oncoffin
    global s_digdepth, s_keypaddigits, s_keypadcode, s_securitycode, s_securitydigits
    global s_crewrevived, s_butlermet
    fr = s_pr
    # coordinates by area (spec 2.1)
    if fr == 38 and tr != 37:
        ta = 0
    if tr == 38 and fr != 37:
        s_station = fr
    if tr == 37 or tr == 46 or tr == 38:
        ta = s_station
        tb = 0
    elif not (tr >= 51 and tr <= 74):
        ta = 0
        tb = 0
    elif tr <= 65:
        tb = 0
    if tr == 66:
        tb = s_level                       # position 0 on the elevator's level
    if tr == 153:
        ta = 0
    s_prevroom = fr
    s_pr = tr
    s_pa = ta
    s_pb = tb
    s_dooropen = 0
    s_airlock = 0
    s_hologramoff = 0
    s_oncoffin = 0
    s_digdepth = 0
    s_keypaddigits = 0
    if tr != 73 and tr != 74:
        s_keypadcode = 0
    s_securitycode = 0
    s_securitydigits = 0
    if not s_randomsdrawn and ((tr >= 1 and tr <= 60) or tr == 94):
        draw_randoms()
    # the revival machine (spec 9.5)
    if tr == 67 and carried(COFFIN):
        say("machine_grabs")
        if not s_coffinlid:
            verb_open(COFFIN)
        place_here(COFFIN)
        if s_coffincontent == 1:
            say("colonist_panics")
            die()
            return
        if s_coffincontent == 2 and not s_crewrevived:
            s_crewrevived = 1
            complete(T_REVIVE)
    if tr == 145 and not s_butlermet:
        say("butler")
        s_butlermet = 1
    describe()


def no_exit(dv):
    global s_question, s_wallbumps
    r = s_pr
    if r >= 1 and r <= 22:
        say("no_web")
        s_question = Q_WEB
    elif r >= 23 and r <= 25:
        say("flop")
    elif r >= 26 and r <= 35:
        say("deep_snow")
    elif r >= 162 and r <= 173:
        say("crate")
    elif r >= 174:
        say("padding")
    elif dv >= 1 and dv <= 8:
        say("bump_wall")
        s_wallbumps = s_wallbumps + 1
        if s_wallbumps % 100 == 0:
            say("medibot")
            say("psychobot")
            enter_room(178, 0, 0)
    else:
        say("cant_go")


# ---------------------------------------------------------------- verbs (spec 7)

def do_verb(o):
    global s_question, s_cupfull, s_lamplit, s_janitor, s_air, s_hologramoff, s_laseroff, s_fire
    global s_dozer, s_pr, s_pa, s_pb, s_floatturns
    if c_reply:
        return
    v = c_verb
    if v >= 1 and v <= 19:
        move(v)
        return
    r = s_pr
    if v == V_ATTACK:
        if r == 53:
            say("cut_wall")
            enter_room(23, 0, 0)
        else:
            say("nothing_to_attack")
    elif v == V_INVENTORY:
        verb_inventory()
    elif v == V_LISTEN:
        say("hear_nothing")
    elif v == V_WELD:
        verb_weld()
    elif v == V_MAGIC:
        say("psychobot")
        enter_room(178, 0, 0)
    elif v == V_QUIT:
        say("really_stop")
        s_question = Q_QUIT
    elif v == V_SAVE:
        if store_ok():
            save_state(SLOT_STORE)
            say("ok")
        else:
            say("facility_missing")
    elif v == V_RESTORE:
        say("really_restore")
        s_question = Q_RESTORE
    elif v == V_RAM:
        if c_verb2 == V_RESTORE:
            restore_from(SLOT_RAM, "ram_first")
        elif c_verb2 == V_SAVE:
            save_state(SLOT_RAM)
            say("ok")
        else:
            rotate(R_NEEDMORE)
    elif v == V_OOPS:
        restore_from(SLOT_OOPS, "oops_limit")
    elif v == V_SCORE:
        arg_clear()
        arg_num(score())
        sayf("score")
    elif v == V_YES or v == V_NO:
        say("didnt_expect")
    elif v == V_WAIT:
        say("time_passes")
    elif v == V_EXAMINE:
        verb_examine(o)
    elif v == V_BLINK:
        verb_blink()
    elif v == V_LOOK:
        if s_digdepth > 0:
            say(HOLEMSG[minimum(s_digdepth, 3) - 1])
        describe()
    elif v == V_TAKE:
        verb_take(o)
    elif v == V_DROP or v == V_THROW:
        verb_drop(o)
    elif v == V_WEAR:
        verb_wear(o)
    elif v == V_GIVE:
        verb_give(o)
    elif v == V_FILL:
        if not must_hold(o):
            return
        if o == CUP and r == 91:
            verb_insert(o, N_MACHINE)
        elif o == CUP:
            say("cant_do")
        else:
            sayobj("cant_fill", o)
    elif v == V_EMPTY:
        if not must_hold(o):
            return
        sayobj("cant_empty", o)
    elif v == V_OPEN:
        verb_open(o)
    elif v == V_CLOSE:
        verb_close(o)
    elif v == V_EAT:
        if not reachable(o):
            must_hold(o)
            return
        say("yeuch")
    elif v == V_DRINK:
        if not reachable(o):
            must_hold(o)
            return
        if o != CUP:
            say("silly")
        elif s_cupfull:
            say("custard_tastes")
            s_cupfull = 0
        else:
            say("cup_empty")
    elif v == V_LIGHT:
        if not must_hold(o):
            return
        if o != LAMP:
            say("cant_do")
        elif not inside(BATPAK, LAMP):
            say("no_power")
        elif s_lamplit:
            say("already_lit")
        else:
            say("illuminates")
            s_lamplit = 1
            describe()
    elif v == V_EXTINGUISH:
        if not reachable(o):
            must_hold(o)
            return
        if o != LAMP:
            say("cant_do")
        elif not s_lamplit:
            say("already_is")
        else:
            say("fades_black")
            s_lamplit = 0
    elif v == V_PRESS:
        verb_press(o)
    elif v == V_ATTACH:
        if not reachable(o):
            must_hold(o)
            return
        if o == PROBE and r == 97:
            if s_janitor == 2:
                say("fends_off")
            else:
                sayobj("droid_needs", s_neededpart)
        elif o == FLASK and reachable(HELMET):
            say("flask_joins")
            s_air = 2000
            complete(T_FLASK)
            destroy(FLASK)
        else:
            say("cant_do")
    elif v == V_WAVE:
        if not must_hold(o):
            return
        if o == WAND:
            say("whistles")
            if r >= 136 and r <= 151 and hasreal(r):
                s_hologramoff = 1
                describe()
                return
        elif o == TRAY and r == 128 and not s_laseroff:
            say("tray_reflects")
            s_laseroff = 1
            complete(T_LASER)
            return
        rotate(R_NOTHING)
    elif v == V_PLAY:
        if o != FLUTE:
            say("silly")
            return
        if not must_hold(o):
            return
        add("plays_scale")
        if room_event() == "hijacker_here":
            add("bomb_shatters")
            s_fire = 1
            complete(T_HIJACKER)
        endline()
    elif v == V_RUB:
        rotate(R_NOTHING)
    elif v == V_DIG:
        verb_dig()
    elif v == V_UNTIE:
        say("cant_do")
    elif v == V_INSERT:
        verb_insert(o, c_second)
    elif v == V_TURN:
        if o != KEYS:
            say("cant_do")
            return
        if not must_hold(o):
            return
        if r != 47:
            rotate(R_NOTHING)
        elif s_dozer == 0:
            say("dozer_wont_start")
        else:
            say("dozer_starts")
            if s_dozer < 2:
                s_dozer = 2
            complete(T_STARTDOZER)
    elif v == V_SHOOT:
        if o != GUN:
            say("silly")
            return
        if not must_hold(o):
            return
        if r == 25:
            say("gun_matches")
            s_pr = 26
            s_pa = 0
            s_pb = 0
            s_floatturns = 0
            describe()
        else:
            say("recoil")
    elif v == V_PULL:
        verb_pull(o)
    elif v == V_EXITS:
        verb_exits()
    elif v == V_WORDS or v == V_PICTURES:
        describe()
    elif v == V_CREDITS:
        say("credits")
    elif v == V_HELP:
        verb_help()
    else:
        rotate(R_NOTUNDERSTOOD)


def verb_inventory():
    n = 0
    for o in range(OFIRST, OLAST + 1):
        if kind(o) == K_CARRIED:
            lst[n] = o
            n = n + 1
    if n == 0:
        say("own_nothing")
    else:
        arg_clear()
        arg_list(n, 1)
        sayf("you_own")
    n = 0
    for o in range(OFIRST, OLAST + 1):
        if kind(o) == K_WORN:
            lst[n] = o
            n = n + 1
    if n:
        arg_clear()
        arg_list(n, 1)
        sayf("and_wearing")


def verb_weld():
    global s_dozer
    if s_pr != 28 or s_dozer != 0:
        say("cant_weld_here")
        return
    if not worn(ARMOUR):
        sayobj("cant_weld_without", ARMOUR)
    elif not worn(GLASSES):
        sayobj("cant_weld_without", GLASSES)
    elif not carried(CYLINDERS):
        sayobj("cant_weld_without", CYLINDERS)
    elif not carried(LANCE):
        sayobj("cant_weld_without", LANCE)
    else:
        say("weld_ok")
        s_dozer = 1
        complete(T_MENDDOZER)


def verb_exits():
    n = 0
    p = exits_begin(s_pr)
    e = exits_end(s_pr)
    while p < e:
        if not ex_hidden(p):
            lst[n] = ex_dir(p)
            lsx[n] = 0
            n = n + 1
        p = p + 2
    if n == 0:
        say("find_nothing")
    else:
        arg_clear()
        arg_list(n, 2)
        if n == 1:
            sayf("an_exit_leads")
        else:
            sayf("exits_leading")


def verb_help():
    r = s_pr
    if r == 174:
        say("help_coffin")
    elif r >= 68 and r <= 72:
        say("help_nightingale")
    elif r == 63:
        say("help_elevator")
    elif r == 136 or r == 179:
        say("help_blink")
    else:
        say("help_none")
        say("credits")


def arg_code3(a, b, c):
    """colour(a,1) colour(b,2) colour(c,3), as the lights show a coffin."""
    arg_colour(a, 1)
    arg_text("_sp")
    arg_colour(b, 2)
    arg_text("_sp")
    arg_colour(c, 3)


def verb_examine(o):
    global s_probefound, s_consoleitem
    room = s_pr
    if o == 0:
        if room == 142:
            say("feel_pit")
        elif room == 63:
            say("trap_floor")
            say("trap_ceiling")
        elif room == 60:
            say("trap_ceiling")
        elif room == 52 or room == 53:
            say("tube_thin")
        elif room == 174:
            say("notice_lever")
        elif room == 89:
            say("leds_under_bed")
            if not s_probefound:
                s_probefound = 1
                place_here(PROBE)
        elif room == 28:
            say("signs_of_digging")
        elif room == 102:
            say("notice_admin")
        elif room == 103:
            say("notice_stores")
        elif room >= 142 and room <= 155:
            verb_examine(N_BUTTON)
        else:
            say("find_nothing")
        return
    if o == N_TRAPDOOR:
        say("trapdoor_desc")
        return
    # console menu items and the screen (spec 9.8)
    if s_consolemenu and room == 179:
        if o == N_SCREEN:
            add("screen_shows")
            add(MENU_TEXT[s_consolemenu])
            endline()
            return
        if o >= N_COLOUR and o <= N_COLOUR + 9:
            item = o - N_COLOUR
            if item == 0 or item > MENU_COUNT[s_consolemenu]:
                say("silly")
                return
            say("becomes_brighter")
            s_consoleitem = item
            return
    if o >= N_COLOUR and o <= N_COLOUR + 9:
        o = N_BUTTON                      # elsewhere a colour means its button
    if o == N_BUTTON:
        anyb = 0
        if room == 52 or room == 66 or (room >= 68 and room <= 74):
            arg_clear()
            arg_colour(s_pa, 1)
            arg_text("_sp")
            arg_colour(s_pb, 2)
            if room >= 71:
                arg_text("_sp")
                arg_colour(s_keypadcode, 3)
            sayf("lights_are")
            anyb = 1
        if inlist(room, LIGHTS_ROOMS):
            say("panel_ten")
            anyb = 1
        if room >= 152 and room <= 157:
            say("panel_two")
            anyb = 1
        if inlist(room, EASY_BUTTON_ROOMS):
            say("button_easy")
            anyb = 1
        if not anyb:
            say("cant_see_it")
        return
    if o == N_MACHINE:
        if room == 91:
            say("nutrimat_psionic")
        elif room == 178:
            say("nutrimat_loose")
        else:
            say("nothing_special")
        return
    if o > OLAST:
        say("nothing_special")
        return
    if not reachable(o):
        must_hold(o)
        return
    # the body still holding its belongings: you find them
    if o == BODY and inside(NECKLACE, BODY):
        n = 0
        for i in range(OFIRST, OLAST + 1):
            if inside(i, BODY):
                lst[n] = i
                n = n + 1
                setloc(i, K_INROOM, s_pr, s_pa, s_pb, 0)
        arg_clear()
        arg_list(n, 0)
        sayf("you_find")
        return
    # the video viewer loaded with the batpak and mempak
    if o == VIEWER and inside(BATPAK, VIEWER) and inside(MEMPAK, VIEWER):
        complete(T_VIEWER)
        arg_clear()
        arg_code3(2, 9, s_playercoffin)
        sayf("coffin_code_is")
        arg_clear()
        arg_code3(s_crew_a, s_crew_b, s_crewnumber)
        sayf("crew_code_is")
        return
    endline()
    if o == BRACELET or o == COFFIN:
        add_trimdot(objexam(o))
        arg_clear()
        arg_text("_sp")
        if o == BRACELET:
            arg_colour(room, 1)
            arg_text("_sp")
            arg_colour(s_pa, 2)
        else:
            arg_code3(s_prod_a, s_prod_b, s_coffinnumber)
        arg_text("_dot")
        add_arg()
    else:
        add(objexam(o))
    endline()
    if o == COFFIN and s_coffinlid:
        say(COFFINMSG[s_coffincontent])
    if o == TRAY or o == TABLE or o == TOOLBOX or o == VIEWER or o == LAMP:
        if o == TOOLBOX and not s_toolboxopen:
            say("tight_shut")
            return
        n = 0
        for i in range(OFIRST, OLAST + 1):
            if inside(i, o):
                lst[n] = i
                n = n + 1
        if n:
            arg_clear()
            arg_list(n, 0)
            sayf("it_holds")


def verb_blink():
    global s_consolemenu, s_consoleitem
    if not s_consolemenu or not s_consoleitem:
        rotate(R_NOTHING)
        return
    complete(T_COMPUTER)
    target = MENU_ITEMS[MENU_FIRST[s_consolemenu] + s_consoleitem - 1]
    add("screen_changes")
    if target > 0:
        s_consolemenu = target
        s_consoleitem = 0
        add(MENU_TEXT[target])
    else:
        add(LEAVES[-target - 1])
        add("return_to_menu")
    endline()


def verb_take(o):
    global s_redcredit, s_greencredit
    room = s_pr
    if o == COFFIN:
        if s_crewrevived:
            say("cant_do")
        elif s_oncoffin:
            say("silly")
        elif not held(STACKER):
            say("too_heavy")
        elif not here(COFFIN):
            sayobj("cant_see", o)
        else:
            carry(o)
            say("stacker_helps")
        return
    if not here(o):
        if worn(o):
            say("ok")
            carry(o)
        elif carried(o):
            sayobj("already_have", o)
        elif o > OLAST or o == 0:
            say("cant_do")
        else:
            sayobj("cant_see", o)
        return
    if room == 103 and s_redcredit <= 0:
        say("where_red_ticket")
        return
    if room == 102 and s_greencredit <= 0:
        say("hand_over_green")
        return
    if (o >= REDFORM and o <= GREENFORM) or o == LANCE:
        if s_authorisation < o:
            rotate(R_NEEDFORM)
            return
    if o == BATPAK and (inside(BATPAK, VIEWER) or inside(BATPAK, LAMP)):
        if not carried(SCREWDRIVER):
            say("battery_deep")
            return
        say("lever_out")
        carry(o)
    elif carried_count() < s_carrylimit:
        say("ok")
        carry(o)
    else:
        sayobj("too_much", o)
        return
    if room == 103:
        s_redcredit = s_redcredit - 1
    if room == 102:
        s_greencredit = s_greencredit - 1


def verb_drop(o):
    global s_rampclean
    if not must_hold(o):
        return
    say("ok")
    place_here(o)
    if o == CAT:
        say("cat_cleaning")
        if room_event() == "ramp_slime":
            say("cleans_ramp")
            s_rampclean = 1
            complete(T_CLEANRAMP)
    elif here(CAT) and kind(CAT) == K_INROOM:
        sayobj("cat_sucks", o)
        place(o, 99, 0, 0)


def verb_wear(o):
    if worn(o):
        sayobj("already_have", o)
        return
    if not here(o) and not must_hold(o):
        return
    if o < OFIRST or o > 89:
        say("silly")
        return
    say("ok")
    setloc(o, K_WORN, 0, 0, 0, 0)


def recycle(o):
    if o == REDTICKET:
        place(o, 104, 0, 0)
    elif o == GREENTICKET:
        place(o, 105, 0, 0)
    elif o == REDFORM or o == YELLOWFORM:
        place(o, 103, 0, 0)
    elif o == ORANGEFORM or o == GREENFORM:
        place(o, 102, 0, 0)
    else:
        destroy(o)


def verb_give(o):
    global s_authorisation, s_redcredit, s_greencredit, s_janitor, s_cupfull
    if not must_hold(o):
        return
    room = s_pr
    if room == 102 or room == 103:
        if o == DEBTCARD:
            say("nicely")
            s_authorisation = 1000
            s_redcredit = 255
            destroy(o)
            return
        if o == REDTICKET or o == GREENTICKET:
            if not ((room == 103 and o == REDTICKET) or (room == 102 and o == GREENTICKET)):
                say("no_good")
                return
            say("take_something")
            if room == 103:
                s_redcredit = s_redcredit + 1
            else:
                s_greencredit = s_greencredit + 1
            recycle(o)
            return
        if o >= REDFORM and o <= GREENFORM:
            if not ((room == 102 and (o == REDFORM or o == YELLOWFORM)) or
                    (room == 103 and (o == ORANGEFORM or o == GREENFORM))):
                say("no_good")
                return
            say("spose")
            if o == GREENFORM:
                s_authorisation = 1000
            else:
                s_authorisation = o + 1
            recycle(o)
            return
        sayobj("crushes", o)
        destroy(o)
        return
    if room == 97 and s_janitor == 0:
        add("tries_it")
        add("_sp")
        destroy(o)
        if o == s_neededpart:
            add("mended_ok")
            endline()
            s_janitor = 1
            carry(HELMET)
            complete(T_JANITOR)
        else:
            add("graunch")
            endline()
            s_janitor = 2
        return
    if room_event() == "coffin_held":
        if o != CUP or not s_cupfull:
            say("silly")
            return
        arg_clear()
        arg_colour(s_habcode, 3)
        sayf("crew_drinks")
        complete(T_LEARNCODE)
        destroy(o)
        s_cupfull = 0
        return
    say("no_one_to_give")


def room_has_door():
    p = exits_begin(s_pr)
    e = exits_end(s_pr)
    while p < e:
        if ex_door(p):
            return 1
        p = p + 2
    return 0


def verb_open(o):
    global s_dooropen, s_toolboxopen, s_coffinlid, s_coffincontent
    if o == 0 or o > OLAST:
        if not roomexists(s_pr) or not room_has_door():
            say("nothing_to_open")
        elif s_pr == 60 and not carried(SPANNER):
            say("need_spanner")
        elif s_dooropen:
            say("already_open")
        elif inlist(s_pr, SMOOTH_DOOR_ROOMS):
            say("door_too_smooth")
        else:
            say("door_slides_open")
            s_dooropen = 1
        return
    if not reachable(o):
        must_hold(o)
        return
    if o == TOOLBOX:
        if s_toolboxopen:
            say("already_open")
        else:
            s_toolboxopen = 1
            say("ok")
        return
    if o == COFFIN:
        if s_coffinlid:
            say("already_open")
            return
        s_coffinlid = 1
        if s_prod_r == 73 and s_prod_a == 2 and s_prod_b == 9 and s_coffinnumber == s_playercoffin:
            s_coffincontent = 0
            say("coffin_empty")
        elif (s_prod_r == s_crew_r and s_prod_a == s_crew_a and s_prod_b == s_crew_b and
              s_coffinnumber == s_crewnumber):
            s_coffincontent = 2
            say("crew_inside")
        else:
            s_coffincontent = 1
            say("colonist_inside")
        return
    say("cant_do")


def verb_close(o):
    global s_dooropen, s_toolboxopen, s_coffinlid
    if o == N_EYES:
        verb_blink()
        return
    if o == 0 or o > OLAST:
        if not roomexists(s_pr) or not room_has_door():
            say("nothing_to_close")
        elif not s_dooropen:
            say("already_closed")
        else:
            s_dooropen = 0
            say("ok")
        return
    if not reachable(o):
        must_hold(o)
        return
    if o == TOOLBOX:
        if not s_toolboxopen:
            say("already_closed")
        else:
            s_toolboxopen = 0
            say("ok")
    elif o == COFFIN:
        if not s_coffinlid:
            say("already_closed")
        else:
            s_coffinlid = 0
            say("ok")
    else:
        say("cant_do")


def verb_press(o):
    global s_dooropen, s_station, s_pa, s_level, s_securitycode, s_securitydigits, s_airlock, s_fire
    room = s_pr
    colour = -1
    if o >= N_COLOUR and o <= N_COLOUR + 9 and room != 179:
        colour = o - N_COLOUR
        o = N_BUTTON
    if o == N_LEVER:
        verb_pull(o)
        return
    if o == N_DOOR:
        verb_open(o)
        return
    if o != N_BUTTON:
        if o > 199:
            rotate(R_REPHRASE)
            return
        if not must_hold(o):
            return
        if o == EXTINGUISHER:
            add("gas_blasts")
            if room == 151 and s_fire > 0:
                add("_sp")
                add("kills_fire")
                s_fire = -1
            endline()
        elif o == PAINT:
            say("paint_puffs")
        else:
            say("cant_do")
        return
    if room == 37:
        say("shuttle_arrives")
        s_dooropen = 1
    elif room == 46:
        say("shuttle_rushes")
        s_dooropen = 1
        complete(T_SNOWRAIL)
        if s_station >= 33:
            s_station = 26
        else:
            s_station = s_station + 1
        s_pa = s_station
    elif room == 55 or room == 66:
        if not s_crewrevived and s_level >= 9:
            say("colonist_loose")
        else:
            say("elevator_arrives")
            s_dooropen = 1
    elif room == 63:
        if colour < 0:
            rotate(R_REPHRASE)
            return
        s_level = colour
        say("floor_shakes")
        s_dooropen = 1
    elif room == 71 or room == 72:
        if colour < 0:
            rotate(R_REPHRASE)
            return
        press_keypad(colour)
    elif room == 108:
        if colour < 0:
            rotate(R_REPHRASE)
            return
        s_securitycode = s_securitycode * 10 + colour
        s_securitydigits = s_securitydigits + 1
        if s_securitycode == s_habcode and s_randomsdrawn:
            say("door_slides_open")
            s_dooropen = 1
            complete(T_SECURITY)
        elif s_securitydigits >= 3:
            s_securitycode = 0
            s_securitydigits = 0
            say("raspberry")
        else:
            say("beep")
    elif room >= 152 and room <= 157:
        if colour < 0:
            rotate(R_REPHRASE)
        elif colour == 4 or colour == 5:
            s_airlock = N_COLOUR + colour
            say("door_slides_open")
        else:
            say("silly")
    elif inlist(room, PRESS_DOOR_ROOMS):
        s_dooropen = 1
        say("door_slides_open")
    else:
        say("cant_see_it")


def press_keypad(digit):
    global s_prod_out, s_keypadcode, s_keypaddigits, s_coffinlid, s_prod_r, s_prod_a, s_prod_b
    global s_prod_num, s_coffinnumber
    if s_prod_out:
        onslab = (kind(COFFIN) == K_INROOM and s_lr[COFFIN] == s_prod_r and s_la[COFFIN] == s_prod_a and
                  s_lb[COFFIN] == s_prod_b)
        if not onslab:
            say("return_coffin")
            return
        if s_prod_r == s_pr + 2 and s_prod_a == s_pa and s_prod_b == s_pb:
            say("coffin_slides_away")
        setloc(COFFIN, K_HIDDEN, 0, 0, 0, 0)
        s_prod_out = 0
        s_keypadcode = 0
        s_keypaddigits = 0
        s_coffinlid = 0
    s_keypadcode = s_keypadcode * 10 + digit
    s_keypaddigits = s_keypaddigits + 1
    arg_clear()
    arg_code3(s_pa, s_pb, s_keypadcode)
    sayf("lights_flicker")
    if s_keypaddigits >= 3:
        say("coffin_slides_out")
        place(COFFIN, s_pr + 2, s_pa, s_pb)
        s_prod_out = 1
        s_prod_r = s_pr + 2
        s_prod_a = s_pa
        s_prod_b = s_pb
        s_prod_num = s_keypadcode
        s_coffinnumber = s_keypadcode
        s_coffinlid = 0
        complete(T_NEWCOFFIN)


def put_into(o, c):
    if o > 128 and o != VIEWER:
        return 0
    if not reachable(c):
        return 0
    ok = 0
    if o == MEMPAK and c == VIEWER:
        ok = 1
    if o == BATPAK and (c == LAMP or c == VIEWER):
        ok = 1
    small = ((o >= 82 and o <= 84) or o == 90 or o == 91 or o == 93 or (o >= 102 and o <= 109) or
             o == 117 or o == 118 or (o >= 120 and o <= 122))
    if small and c == TOOLBOX:
        ok = 1
    bulky = o == BODY or o == COFFIN or o == LASER or o == BOMB
    if not bulky and (c == TRAY or c == TABLE):
        ok = 1
    if not ok:
        return 0
    setloc(o, K_INSIDE, 0, 0, 0, c)
    return 1


def verb_insert(o, container):
    global s_cupfull
    if not must_hold(o):
        return
    if container >= OFIRST and container <= OLAST:
        if put_into(o, container):
            say("ok")
        else:
            say("cant_do")
        return
    if s_pr == 91 and (container == 0 or container == N_MACHINE or container > OLAST):
        if o == CUP:
            s_cupfull = 1
            complete(T_FILLCUP)
            say("machine_fills")
        elif container == N_MACHINE:
            say("machine_fills")
        else:
            say("trashbank")
            place(o, 97, 0, 0)
        return
    for i in range(len(INSERT_TRY)):
        if put_into(o, INSERT_TRY[i]):
            say("ok")
            return
    say("cant_do")


def verb_pull(o):
    global s_leverpulled, s_cellpulls
    room = s_pr
    if o == N_LEVER and room == 174 and not s_leverpulled:
        say("coffin_wake")
        s_leverpulled = 1
        complete(T_OPENCOFFIN)
        describe()
        return
    if o == N_LEVER and room == 132:
        if s_dozer >= 2:
            win()
        else:
            say("fuel_unavailable")
        return
    if room == 178:
        say("moves_bit")
        s_cellpulls = s_cellpulls + 1
        if s_cellpulls >= 2:
            describe()
        return
    rotate(R_NOTHING)


def verb_dig():
    global s_digdepth
    room = s_pr
    if not carried(SHOVEL):
        say("no_dig_tool")
        return
    if room < 26:
        say("cant_dig_here")
        return
    if room > 35:
        say("dent_shovel")
        return
    s_digdepth = s_digdepth + 1
    if room == 28:
        if kind(KEYS) == K_HIDDEN:
            sayobj("you_find", KEYS)
            place_here(KEYS)
        else:
            arg_clear()
            arg_text("_nothing")
            sayf("you_find")
    say(HOLEMSG[minimum(s_digdepth, 4) - 1])
    if s_digdepth >= 4:
        die()
