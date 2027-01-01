import random
import pygame
from town import TOWN

SIZE = 40
STEPS = {pygame.K_RIGHT: (1, 0), pygame.K_LEFT: (-1, 0),
         pygame.K_DOWN: (0, 1), pygame.K_UP: (0, -1)}
pygame.init()
screen = pygame.display.set_mode((24 * SIZE, 13 * SIZE))
clock = pygame.time.Clock()
font = pygame.font.Font(None, 60)

water = set()
for y, line in enumerate(TOWN.split()):
    for x, letter in enumerate(line):
        if letter == ".":
            water.add((x, y))
print("squares of water:", len(water))

boat = (10, 5)
hunter = (1, 5)
pictures = 0
survived = 0

def square(place, colour):
    x, y = place
    pygame.draw.rect(screen, colour, (x * SIZE, y * SIZE, 39, 39))

def lamp(place, colour, size):
    x, y = place
    middle = (x * SIZE + 20, y * SIZE + 20)
    pygame.draw.circle(screen, colour, middle, size)

def straight(me, boat):
    x, y = me
    side, down = boat[0] - x, boat[1] - y
    if abs(side) > abs(down):
        new = (x + 1, y) if side > 0 else (x - 1, y)
    else:
        new = (x, y + 1) if down > 0 else (x, y - 1)
    return new if new in water else me

def around(place):
    x, y = place
    return [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)]

def drunk(me, boat):
    new = random.choice(around(me))
    return new if new in water else me

def flood(start):
    came_from = {start: None}
    waiting = [start]
    while waiting:
        here = waiting.pop(0)
        for new in around(here):
            if new in water and new not in came_from:
                came_from[new] = here
                waiting.append(new)
    return came_from

def flooder(me, boat):
    came_from = flood(boat)
    if me not in came_from:
        return me
    return came_from[me]

def way(place, came_from):
    squares = []
    while place in came_from:
        squares.append(place)
        place = came_from[place]
    return squares

def journey(brain, me):
    for steps in range(5000):
        if me == boat:
            return steps
        me = brain(me, boat)
    return None

def report(name, brain):
    arrived, total = 0, 0
    for start in water:
        steps = journey(brain, start)
        if steps is not None:
            arrived += 1
            total += steps
    print(name, arrived, "of", len(water), "average", total // arrived)

report("straight", straight)
report("drunk", drunk)
report("flooder", flooder)
print("from the start:", journey(flooder, hunter))

while True:
    for event in pygame.event.get():
        if event.type == pygame.QUIT:
            raise SystemExit
        if event.type == pygame.KEYDOWN and event.key in STEPS:
            side, down = STEPS[event.key]
            new = (boat[0] + side, boat[1] + down)
            if new in water and hunter != boat:
                boat = new
        if event.type == pygame.KEYDOWN and event.key == pygame.K_r:
            boat, hunter, pictures, survived = (10, 5), (1, 5), 0, 0
    pictures += 1
    if pictures % 12 == 0 and hunter != boat:
        hunter = flooder(hunter, boat)
    if hunter != boat:
        survived += 1
    screen.fill((38, 40, 56))
    for place in water:
        square(place, (16, 58, 88))
    came_from = flood(boat)
    count = pictures * 2
    for n, place in enumerate(came_from):
        if n < count:
            square(place, (16, max(60, 200 - n), 170))
    for place in way(hunter, came_from):
        lamp(place, "red", 5)
    lamp(boat, "gold", 14)
    lamp(hunter, "black", 17)
    lamp(hunter, "red", 8)
    words = f"{survived // 60} seconds"
    if hunter == boat:
        words = f"Caught after {survived // 60} seconds. Press R"
    screen.blit(font.render(words, True, "white"), (50, 0))
    pygame.display.flip()
    clock.tick(60)