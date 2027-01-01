class_name TownMap
extends RefCounted
## Grid map definitions, multi-district layouts, coordinate conversion,
## dynamic hazard blocking, and BFS pathfinding for the flooded town.
## Mirrors the exact 24x13 layout and neighbor order from `town.py` and `chase.py`.

## World-space side length of one grid cell in meters.
const TILE_SIZE: float = 2.0
## Number of columns in the town grid.
const GRID_WIDTH: int = 24
## Number of rows in the town grid.
const GRID_HEIGHT: int = 13
## Starting cell of the player boat (matching `chase.py` / classic district).
const PLAYER_START: Vector2i = Vector2i(10, 5)
## Starting cell of the hunter boat (matching `chase.py` / classic district).
const HUNTER_START: Vector2i = Vector2i(1, 5)

## Ordered list of valid district layout identifiers.
const DISTRICT_IDS: Array[String] = ["classic", "harbor", "market"]
## Default district layout identifier.
const DEFAULT_DISTRICT: String = "classic"

## Exact 24x13 town layout from `town.py`. `#` = building, `.` = navigable water.
const TOWN_ROWS: Array[String] = [
	"########################",
	"#.#........#.....#.....#",
	"#.######.#.#.###.#####.#",
	"#........#.#.#.#.....#.#",
	"##########.#.#.#####.#.#",
	"#........#...#.....#...#",
	"###.########.#.#.#.###.#",
	"#...#..........#.....#.#",
	"#.###.####.###.#...#.#.#",
	"#.....##.#.#.........#.#",
	"#.#.#.##.#.#####.###.#.#",
	"#........#.............#",
	"########################",
]

## Handcrafted 24x13 harbor layout: wide central shipping basin, twin bridges, southern sprint lane.
const HARBOR_ROWS: Array[String] = [
	"########################",
	"#.....#..........#.....#",
	"#.###.#.##.##.##.#.###.#",
	"#.#...#..........#...#.#",
	"#.#.##............##.#.#",
	"#...#...#..##..#...#...#",
	"###.#...#......#...#.###",
	"#...##.##.####.##.##...#",
	"#.#..#...#....#...#..#.#",
	"#.##.###.#.##.#.###.##.#",
	"#....#...#....#...#....#",
	"#......................#",
	"########################",
]

## Handcrafted 24x13 market layout: symmetrical courtyard loops and central crossroads plaza.
const MARKET_ROWS: Array[String] = [
	"########################",
	"#...#....#.##.#....#...#",
	"#.#.#.##.#.##.#.##.#.#.#",
	"#.#...##........##...#.#",
	"#.###.####.##.####.###.#",
	"#.....#..........#.....#",
	"###.#.#.##.##.##.#.#.###",
	"#...#...#..##..#...#...#",
	"#.#####.#.####.#.#####.#",
	"#.#...#.#......#.#...#.#",
	"#.#.#.#.##.##.##.#.#.#.#",
	"#...#..............#...#",
	"########################",
]

## Exact BFS neighbor order from `chase.py`: right, left, down, up.
const BFS_DIRECTIONS: Array[Vector2i] = [
	Vector2i(1, 0),
	Vector2i(-1, 0),
	Vector2i(0, 1),
	Vector2i(0, -1),
]


## Definition of a playable flooded-town district layout and spawn points.
class DistrictDef extends RefCounted:
	var id: String = ""
	var display_name: String = ""
	var seed_offset: int = 0
	var rows: Array[String] = []
	var player_start: Vector2i = Vector2i.ZERO
	var hunter_spawns: Array[Vector2i] = []

	## Constructs a DistrictDef instance.
	func _init(
		p_id: String,
		p_display_name: String,
		p_seed_offset: int,
		p_rows: Array[String],
		p_player_start: Vector2i,
		p_hunter_spawns: Array[Vector2i]
	) -> void:
		id = p_id
		display_name = p_display_name
		seed_offset = p_seed_offset
		rows = p_rows
		player_start = p_player_start
		hunter_spawns = p_hunter_spawns


static var _districts_cache: Dictionary = {}
static var _active_district_id: String = DEFAULT_DISTRICT
static var _blocked_cells: Dictionary = {}


## Lazily builds and returns the dictionary of handcrafted DistrictDef definitions.
static func _get_districts() -> Dictionary:
	if not _districts_cache.is_empty():
		return _districts_cache

	var classic_spawns: Array[Vector2i] = [
		Vector2i(1, 5),
		Vector2i(22, 1),
		Vector2i(22, 11),
		Vector2i(1, 11),
	]
	var corner_spawns: Array[Vector2i] = [
		Vector2i(1, 1),
		Vector2i(22, 11),
		Vector2i(22, 1),
		Vector2i(1, 11),
	]

	_districts_cache = {
		"classic": DistrictDef.new(
			"classic",
			"Classic Quarter",
			0,
			TOWN_ROWS,
			Vector2i(10, 5),
			classic_spawns
		),
		"harbor": DistrictDef.new(
			"harbor",
			"Old Harbor Canals",
			997,
			HARBOR_ROWS,
			Vector2i(11, 4),
			corner_spawns.duplicate()
		),
		"market": DistrictDef.new(
			"market",
			"Sunken Market Maze",
			1994,
			MARKET_ROWS,
			Vector2i(10, 5),
			corner_spawns.duplicate()
		),
	}
	return _districts_cache


## Switches the active district layout, falling back to `classic` for unknown IDs.
## Clears any active blocked hazard cells so coordinates cannot leak across districts.
static func set_active_district(district_id: String) -> void:
	var districts: Dictionary = _get_districts()
	if districts.has(district_id):
		_active_district_id = district_id
	else:
		_active_district_id = DEFAULT_DISTRICT
	clear_blocked_cells()


## Returns the identifier of the currently active district.
static func get_active_district_id() -> String:
	return _active_district_id


## Returns the DistrictDef of the currently active district.
static func get_active_district() -> DistrictDef:
	return get_district(_active_district_id)


## Returns the DistrictDef for `district_id`, falling back to `classic` if unknown.
static func get_district(district_id: String) -> DistrictDef:
	var districts: Dictionary = _get_districts()
	if districts.has(district_id):
		return districts[district_id] as DistrictDef
	return districts[DEFAULT_DISTRICT] as DistrictDef


## Returns the next district identifier in rotation order after `current_id`.
static func get_next_district_id(current_id: String) -> String:
	var idx: int = DISTRICT_IDS.find(current_id)
	if idx == -1:
		return DEFAULT_DISTRICT
	return DISTRICT_IDS[(idx + 1) % DISTRICT_IDS.size()]


## Replaces the active set of temporarily blocked hazard cells (e.g. floodgates).
static func set_blocked_cells(cells: Array[Vector2i]) -> void:
	_blocked_cells.clear()
	for cell: Vector2i in cells:
		if is_in_bounds(cell):
			_blocked_cells[cell] = true


## Clears all temporarily blocked hazard cells.
static func clear_blocked_cells() -> void:
	_blocked_cells.clear()


## Returns a copy of all currently blocked hazard cells.
static func get_blocked_cells() -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for key: Variant in _blocked_cells.keys():
		if key is Vector2i:
			result.append(key as Vector2i)
	return result


## Returns true if `cell` is currently blocked by a dynamic hazard.
static func is_cell_blocked(cell: Vector2i) -> bool:
	return _blocked_cells.has(cell)


## Returns whether `cell` is inside the 24x13 grid bounds.
static func is_in_bounds(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.x < GRID_WIDTH and cell.y >= 0 and cell.y < GRID_HEIGHT


## Returns true if `cell` is inside the grid and contains water (`.`).
## When `respect_hazards` is true, dynamically blocked cells return false.
static func is_water(cell: Vector2i, respect_hazards: bool = false) -> bool:
	if not is_in_bounds(cell):
		return false
	var active_rows: Array[String] = get_active_district().rows
	if active_rows[cell.y][cell.x] != ".":
		return false
	if respect_hazards and _blocked_cells.has(cell):
		return false
	return true


## Returns true if `cell` is water and not blocked by any dynamic hazard.
static func is_navigable_water(cell: Vector2i) -> bool:
	return is_water(cell, true)


## Returns true if `cell` is inside the grid and contains a building (`#`).
static func is_building(cell: Vector2i) -> bool:
	if not is_in_bounds(cell):
		return false
	return get_active_district().rows[cell.y][cell.x] == "#"


## Converts a grid cell coordinate to the world-space center of that tile at height `y`.
static func grid_to_world(cell: Vector2i, y: float = 0.0) -> Vector3:
	return Vector3((float(cell.x) + 0.5) * TILE_SIZE, y, (float(cell.y) + 0.5) * TILE_SIZE)


## Converts a world-space position to its containing grid cell index.
static func world_to_grid(pos: Vector3) -> Vector2i:
	return Vector2i(int(floor(pos.x / TILE_SIZE)), int(floor(pos.z / TILE_SIZE)))


## Returns all water cells in row-major order.
## When `respect_hazards` is true, dynamically blocked cells are excluded.
static func get_water_cells(respect_hazards: bool = false) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	var active_rows: Array[String] = get_active_district().rows
	for gy: int in range(GRID_HEIGHT):
		var row: String = active_rows[gy]
		for gx: int in range(GRID_WIDTH):
			if row[gx] == ".":
				var cell: Vector2i = Vector2i(gx, gy)
				if respect_hazards and _blocked_cells.has(cell):
					continue
				cells.append(cell)
	return cells


## Internal BFS flood fill helper supporting optional hazard awareness.
static func _flood_bfs_internal(target: Vector2i, respect_hazards: bool) -> Dictionary:
	var came_from: Dictionary = {}
	if not is_water(target, respect_hazards):
		return came_from

	came_from[target] = null
	var queue: Array[Vector2i] = [target]
	var head: int = 0
	while head < queue.size():
		var current: Vector2i = queue[head]
		head += 1
		for offset: Vector2i in BFS_DIRECTIONS:
			var next_cell: Vector2i = current + offset
			if is_water(next_cell, respect_hazards) and not came_from.has(next_cell):
				came_from[next_cell] = current
				queue.append(next_cell)
	return came_from


## Runs a breadth-first flood fill outward from `target` over structural water cells,
## ignoring dynamic hazards. Uses the exact neighbor order from `chase.py`.
static func flood_bfs(target: Vector2i) -> Dictionary:
	return _flood_bfs_internal(target, false)


## Runs a breadth-first flood fill outward from `target` over navigable water cells,
## respecting dynamically blocked hazard cells.
static func flood_bfs_navigable(target: Vector2i) -> Dictionary:
	return _flood_bfs_internal(target, true)


## Computes BFS step distances from `origin` to every reachable water cell.
## Returns a Dictionary mapping `Vector2i` cell -> `int` distance.
static func compute_bfs_distances(origin: Vector2i, respect_hazards: bool = true) -> Dictionary:
	var distances: Dictionary = {}
	if not is_water(origin, respect_hazards):
		return distances

	distances[origin] = 0
	var queue: Array[Vector2i] = [origin]
	var head: int = 0
	while head < queue.size():
		var current: Vector2i = queue[head]
		head += 1
		var next_dist: int = int(distances[current]) + 1
		for offset: Vector2i in BFS_DIRECTIONS:
			var next_cell: Vector2i = current + offset
			if is_water(next_cell, respect_hazards) and not distances.has(next_cell):
				distances[next_cell] = next_dist
				queue.append(next_cell)
	return distances


## Computes the next adjacent water cell for a hunter moving toward `target_cell` via BFS.
## Returns `hunter_cell` if already at the target or unreachable.
static func next_hunter_step(
	hunter_cell: Vector2i,
	target_cell: Vector2i,
	respect_hazards: bool = false
) -> Vector2i:
	if hunter_cell == target_cell:
		return hunter_cell
	var came_from: Dictionary = _flood_bfs_internal(target_cell, respect_hazards)
	if not came_from.has(hunter_cell):
		return hunter_cell
	var step: Variant = came_from[hunter_cell]
	if step is Vector2i:
		return step as Vector2i
	return hunter_cell


## Traces the shortest path starting at `start_cell` following parent pointers in `came_from`.
## Returns the ordered array of cells including both `start_cell` and the BFS target.
static func trace_path(start_cell: Vector2i, came_from: Dictionary) -> Array[Vector2i]:
	var path: Array[Vector2i] = []
	var current: Variant = start_cell
	while current != null and came_from.has(current):
		var cell: Vector2i = current as Vector2i
		path.append(cell)
		current = came_from[cell]
	return path


## Verifies that `candidate` is currently navigable water, not in `required_cells`,
## and that temporarily blocking it preserves 4-connectivity across ALL remaining
## navigable water cells (preventing isolated pockets or trapped boats).
static func can_block_cell_safely(
	candidate: Vector2i,
	required_cells: Array[Vector2i]
) -> bool:
	if not is_navigable_water(candidate):
		return false
	if required_cells.has(candidate):
		return false

	var remaining: Array[Vector2i] = []
	for cell: Vector2i in get_water_cells(true):
		if cell != candidate:
			remaining.append(cell)

	if remaining.is_empty():
		return false

	var start_cell: Vector2i = remaining[0]
	if not required_cells.is_empty():
		for req: Vector2i in required_cells:
			if not is_navigable_water(req):
				return false
		start_cell = required_cells[0]

	var visited: Dictionary = {start_cell: true}
	var queue: Array[Vector2i] = [start_cell]
	var head: int = 0
	while head < queue.size():
		var current: Vector2i = queue[head]
		head += 1
		for offset: Vector2i in BFS_DIRECTIONS:
			var next_cell: Vector2i = current + offset
			if next_cell == candidate:
				continue
			if is_navigable_water(next_cell) and not visited.has(next_cell):
				visited[next_cell] = true
				queue.append(next_cell)

	return visited.size() == remaining.size()
