"""Generate 3D glTF (.glb) assets and seamless 512x512 PNG textures for Flooded Town.

Run headlessly with Blender 5.2:
    blender --background --python generate_assets.py

Coordinate convention:
    Blender uses +X right, +Y forward, +Z up.
    With glTF export_yup=True, Blender (x, y, z) maps to Godot (x, z, -y):
      - Blender +Y -> Godot -Z (boat bow forward)
      - Blender +Z -> Godot +Y (vertical up, Z=0 waterline -> Y=0 water surface)
      - Blender +X -> Godot +X (east)
"""

from __future__ import annotations

import math
import os
import random
from typing import Dict, List, Sequence, Tuple

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
PROJECT_ROOT = os.path.dirname(SCRIPT_DIR)
MODELS_DIR = os.path.join(PROJECT_ROOT, "flooded_town_godot", "assets", "models")
TEXTURES_DIR = os.path.join(PROJECT_ROOT, "flooded_town_godot", "assets", "textures")


def ensure_directories() -> None:
    """Create output model and texture directories if they do not exist."""
    os.makedirs(MODELS_DIR, exist_ok=True)
    os.makedirs(TEXTURES_DIR, exist_ok=True)


def srgb_to_linear(channel: float) -> float:
    """Convert a normalized sRGB channel value [0, 1] to linear light space."""
    if channel <= 0.04045:
        return channel / 12.92
    return ((channel + 0.055) / 1.055) ** 2.4


def hex_to_rgba(hex_str: str, alpha: float = 1.0) -> Tuple[float, float, float, float]:
    """Convert a hex color string (e.g. '#ffd25a') to linear RGBA tuple."""
    h = hex_str.lstrip("#")
    r = srgb_to_linear(int(h[0:2], 16) / 255.0)
    g = srgb_to_linear(int(h[2:4], 16) / 255.0)
    b = srgb_to_linear(int(h[4:6], 16) / 255.0)
    return (r, g, b, alpha)


def reset_scene() -> None:
    """Remove all objects, meshes, materials, and images from the current scene."""
    bpy.ops.wm.read_factory_settings(use_empty=True)


def create_material(
    name: str,
    base_hex: str,
    roughness: float = 0.78,
    metallic: float = 0.0,
    emission_hex: str | None = None,
    emission_strength: float = 0.0,
    specular_ior: float = 0.5,
) -> bpy.types.Material:
    """Create a Principled BSDF material compatible with Blender 5.2 and glTF export."""
    existing = bpy.data.materials.get(name)
    if existing is not None:
        return existing

    mat = bpy.data.materials.new(name=name)
    if bpy.app.version < (5, 0, 0):
        mat.use_nodes = True
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    if bsdf is None:
        bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")

    bsdf.inputs["Base Color"].default_value = hex_to_rgba(base_hex)
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Metallic"].default_value = metallic
    if "Specular IOR Level" in bsdf.inputs:
        bsdf.inputs["Specular IOR Level"].default_value = specular_ior

    if emission_hex is not None and emission_strength > 0.0:
        bsdf.inputs["Emission Color"].default_value = hex_to_rgba(emission_hex)
        bsdf.inputs["Emission Strength"].default_value = emission_strength

    return mat


def set_smooth_shading(mesh: bpy.types.Mesh, smooth: bool) -> None:
    """Apply uniform smooth or flat shading across all polygons of a mesh."""
    if len(mesh.polygons) > 0:
        mesh.polygons.foreach_set("use_smooth", [smooth] * len(mesh.polygons))
    mesh.update()


def link_object(obj: bpy.types.Object) -> bpy.types.Object:
    """Link an object into the active scene collection."""
    bpy.context.scene.collection.objects.link(obj)
    return obj


def create_mesh_object(
    name: str,
    bm: bmesh.types.BMesh,
    material: bpy.types.Material,
    smooth: bool = False,
    recalc_normals: bool = True,
) -> bpy.types.Object:
    """Finalize a BMesh into a scene object with the given material and shading."""
    if recalc_normals:
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    else:
        bm.normal_update()
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    set_smooth_shading(mesh, smooth)
    mesh.materials.append(material)
    obj = bpy.data.objects.new(name, mesh)
    return link_object(obj)


def assign_box_uv(bm: bmesh.types.BMesh, scale: float = 0.5) -> None:
    """Assign clean box-projected UVs to every face in a BMesh."""
    uv_layer = bm.loops.layers.uv.verify()
    for face in bm.faces:
        n = face.normal
        ax, ay, az = abs(n.x), abs(n.y), abs(n.z)
        for loop in face.loops:
            co = loop.vert.co
            if az >= ax and az >= ay:
                u, v = co.x * scale, co.y * scale
            elif ax >= ay and ax >= az:
                u, v = co.y * scale, co.z * scale
            else:
                u, v = co.x * scale, co.z * scale
            loop[uv_layer].uv = (u, v)


def export_selected_glb(objects: Sequence[bpy.types.Object], filename: str) -> Dict[str, object]:
    """Export the given objects as a glTF binary (.glb) and return verification metadata."""
    bpy.ops.object.select_all(action="DESELECT")
    for obj in objects:
        obj.select_set(True)
    bpy.context.view_layer.objects.active = objects[0]

    # Compute combined world-space bounds in Blender coords and converted Godot coords.
    min_b = Vector((float("inf"), float("inf"), float("inf")))
    max_b = Vector((float("-inf"), float("-inf"), float("-inf")))
    materials: List[str] = []
    for obj in objects:
        if obj.type != "MESH":
            continue
        for slot in obj.material_slots:
            if slot.material and slot.material.name not in materials:
                materials.append(slot.material.name)
        for corner in obj.bound_box:
            wc = obj.matrix_world @ Vector(corner)
            min_b.x = min(min_b.x, wc.x)
            min_b.y = min(min_b.y, wc.y)
            min_b.z = min(min_b.z, wc.z)
            max_b.x = max(max_b.x, wc.x)
            max_b.y = max(max_b.y, wc.y)
            max_b.z = max(max_b.z, wc.z)

    out_path = os.path.join(MODELS_DIR, filename)
    bpy.ops.export_scene.gltf(
        filepath=out_path,
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_apply=True,
        export_texcoords=True,
        export_normals=True,
        export_materials="EXPORT",
    )

    # Convert Blender bounds (X, Y, Z) -> Godot bounds (X, Z, -Y).
    godot_min = (min_b.x, min_b.z, -max_b.y)
    godot_max = (max_b.x, max_b.z, -min_b.y)
    godot_size = (
        godot_max[0] - godot_min[0],
        godot_max[1] - godot_min[1],
        godot_max[2] - godot_min[2],
    )
    size_bytes = os.path.getsize(out_path)
    return {
        "file": out_path,
        "bytes": size_bytes,
        "godot_min": godot_min,
        "godot_max": godot_max,
        "godot_size": godot_size,
        "materials": materials,
    }


def make_boat_profile_xy(
    t: float,
    half_len: float,
    max_half_width: float,
    bow_sharpness: float,
    stern_width_ratio: float,
) -> Tuple[float, float]:
    """Compute (half_width, y) along hull station t in [0=stern, 1=bow]."""
    y = -half_len + t * (2.0 * half_len)
    if t >= 0.45:
        u = (t - 0.45) / 0.55
        hw = max_half_width * max(0.0, 1.0 - u**bow_sharpness)
    else:
        u = (0.45 - t) / 0.45
        hw = max_half_width * (1.0 - (1.0 - stern_width_ratio) * (u**1.8))
    return hw, y


def build_lofted_hull_shell(
    name: str,
    half_len: float,
    max_half_width: float,
    deck_z: float,
    gunwale_z: float,
    wall_thickness: float,
    bow_sharpness: float,
    stern_width_ratio: float,
    sheer_bow_lift: float,
    hull_mat: bpy.types.Material,
    gunwale_mat: bpy.types.Material,
    inner_mat: bpy.types.Material,
    stations: int = 18,
) -> List[bpy.types.Object]:
    """Build a wooden/armored boat hull shell, dark gunwale rim, and recessed inner floor."""
    objs: List[bpy.types.Object] = []

    # 1. Outer hull shell (closed solid with recessed cockpit opening above deck_z).
    bm = bmesh.new()
    outer_bottom: List[Tuple[bmesh.types.BMVert, bmesh.types.BMVert]] = []
    outer_mid: List[Tuple[bmesh.types.BMVert, bmesh.types.BMVert]] = []
    outer_top: List[Tuple[bmesh.types.BMVert, bmesh.types.BMVert]] = []
    inner_top: List[Tuple[bmesh.types.BMVert, bmesh.types.BMVert]] = []
    inner_floor: List[Tuple[bmesh.types.BMVert, bmesh.types.BMVert]] = []

    for i in range(stations + 1):
        t = i / stations
        hw, y = make_boat_profile_xy(t, half_len, max_half_width, bow_sharpness, stern_width_ratio)
        # Keep a tiny non-zero bow tip width to avoid degenerate quads.
        hw_outer = max(0.018, hw)
        hw_bot = max(0.010, hw_outer * 0.72)
        hw_in = max(0.008, hw_outer - wall_thickness)
        hw_fl = max(0.006, hw_in * 0.80)

        sheer_lift = sheer_bow_lift * (max(0.0, t - 0.5) / 0.5) ** 1.6
        if t < 0.25:
            sheer_lift += sheer_bow_lift * 0.28 * ((0.25 - t) / 0.25) ** 1.5
        z_top = gunwale_z + sheer_lift
        z_mid = 0.09 + 0.03 * (t**2)
        z_bot = 0.00
        z_fl = deck_z + 0.01 * (t**2)

        outer_bottom.append((bm.verts.new((-hw_bot, y, z_bot)), bm.verts.new((hw_bot, y, z_bot))))
        outer_mid.append((bm.verts.new((-hw_outer * 0.94, y, z_mid)), bm.verts.new((hw_outer * 0.94, y, z_mid))))
        outer_top.append((bm.verts.new((-hw_outer, y, z_top)), bm.verts.new((hw_outer, y, z_top))))
        inner_top.append((bm.verts.new((-hw_in, y, z_top)), bm.verts.new((hw_in, y, z_top))))
        inner_floor.append((bm.verts.new((-hw_fl, y, z_fl)), bm.verts.new((hw_fl, y, z_fl))))

    for i in range(stations):
        # Bottom keel flat
        bm.faces.new((outer_bottom[i][0], outer_bottom[i + 1][0], outer_bottom[i + 1][1], outer_bottom[i][1]))
        # Port side (lower + upper)
        bm.faces.new((outer_bottom[i][0], outer_mid[i][0], outer_mid[i + 1][0], outer_bottom[i + 1][0]))
        bm.faces.new((outer_mid[i][0], outer_top[i][0], outer_top[i + 1][0], outer_mid[i + 1][0]))
        # Starboard side (lower + upper)
        bm.faces.new((outer_bottom[i][1], outer_bottom[i + 1][1], outer_mid[i + 1][1], outer_mid[i][1]))
        bm.faces.new((outer_mid[i][1], outer_mid[i + 1][1], outer_top[i + 1][1], outer_top[i][1]))
        # Gunwale top lip
        bm.faces.new((outer_top[i][0], inner_top[i][0], inner_top[i + 1][0], outer_top[i + 1][0]))
        bm.faces.new((outer_top[i][1], outer_top[i + 1][1], inner_top[i + 1][1], inner_top[i][1]))
        # Inner walls
        bm.faces.new((inner_top[i][0], inner_floor[i][0], inner_floor[i + 1][0], inner_top[i + 1][0]))
        bm.faces.new((inner_top[i][1], inner_top[i + 1][1], inner_floor[i + 1][1], inner_floor[i][1]))
        # Cockpit floor
        bm.faces.new((inner_floor[i][0], inner_floor[i][1], inner_floor[i + 1][1], inner_floor[i + 1][0]))

    # Close stern transom (i=0)
    bm.faces.new((outer_bottom[0][0], outer_bottom[0][1], outer_mid[0][1], outer_mid[0][0]))
    bm.faces.new((outer_mid[0][0], outer_mid[0][1], outer_top[0][1], outer_top[0][0]))
    bm.faces.new((outer_top[0][0], outer_top[0][1], inner_top[0][1], inner_top[0][0]))
    bm.faces.new((inner_top[0][0], inner_top[0][1], inner_floor[0][1], inner_floor[0][0]))

    # Close bow prow (i=stations)
    s = stations
    bm.faces.new((outer_bottom[s][1], outer_bottom[s][0], outer_mid[s][0], outer_mid[s][1]))
    bm.faces.new((outer_mid[s][1], outer_mid[s][0], outer_top[s][0], outer_top[s][1]))
    bm.faces.new((outer_top[s][1], outer_top[s][0], inner_top[s][0], inner_top[s][1]))
    bm.faces.new((inner_top[s][1], inner_top[s][0], inner_floor[s][0], inner_floor[s][1]))

    assign_box_uv(bm, scale=1.0)
    hull_obj = create_mesh_object(f"{name}_Hull", bm, hull_mat, smooth=True)
    objs.append(hull_obj)

    # 2. Separate dark gunwale rim bead around sheer line so it reads crisply top-down.
    bm_rim = bmesh.new()
    rim_r = wall_thickness * 0.62
    for side in (-1.0, 1.0):
        ring_prev = None
        for i in range(stations + 1):
            t = i / stations
            hw, y = make_boat_profile_xy(t, half_len, max_half_width, bow_sharpness, stern_width_ratio)
            hw_outer = max(0.018, hw)
            sheer_lift = sheer_bow_lift * (max(0.0, t - 0.5) / 0.5) ** 1.6
            if t < 0.25:
                sheer_lift += sheer_bow_lift * 0.28 * ((0.25 - t) / 0.25) ** 1.5
            cx = side * max(0.012, hw_outer - wall_thickness * 0.5)
            cz = gunwale_z + sheer_lift + 0.012
            ring = []
            for k in range(6):
                ang = (2.0 * math.pi * k) / 6.0
                ring.append(bm_rim.verts.new((cx + math.cos(ang) * rim_r, y, cz + math.sin(ang) * (rim_r * 0.65))))
            if ring_prev is not None:
                for k in range(6):
                    kn = (k + 1) % 6
                    if side < 0:
                        bm_rim.faces.new((ring_prev[k], ring[k], ring[kn], ring_prev[kn]))
                    else:
                        bm_rim.faces.new((ring_prev[k], ring_prev[kn], ring[kn], ring[k]))
            ring_prev = ring

    # Stern transom cap bar
    hw0, y0 = make_boat_profile_xy(0.0, half_len, max_half_width, bow_sharpness, stern_width_ratio)
    z0 = gunwale_z + sheer_bow_lift * 0.28 + 0.012
    bmesh.ops.create_cube(
        bm_rim,
        size=1.0,
        matrix=Matrix.Translation((0.0, y0 + 0.02, z0))
        @ Matrix.Diagonal((max(0.05, hw0 * 2.0 - 0.02), rim_r * 2.2, rim_r * 1.3, 1.0)),
    )
    assign_box_uv(bm_rim, scale=1.5)
    objs.append(create_mesh_object(f"{name}_Gunwale", bm_rim, gunwale_mat, smooth=True))

    # 3. Recessed floor deck plate for crisp inner contrast.
    bm_fl = bmesh.new()
    fl_pts = []
    for i in range(stations + 1):
        t = i / stations
        hw, y = make_boat_profile_xy(t, half_len, max_half_width, bow_sharpness, stern_width_ratio)
        hw_in = max(0.012, max(0.018, hw) - wall_thickness * 1.08)
        fl_pts.append((bm_fl.verts.new((-hw_in * 0.85, y, deck_z + 0.018)), bm_fl.verts.new((hw_in * 0.85, y, deck_z + 0.018))))
    for i in range(stations):
        bm_fl.faces.new((fl_pts[i][0], fl_pts[i][1], fl_pts[i + 1][1], fl_pts[i + 1][0]))
    assign_box_uv(bm_fl, scale=1.5)
    objs.append(create_mesh_object(f"{name}_Floor", bm_fl, inner_mat, smooth=False))

    return objs


def generate_player_boat() -> Dict[str, object]:
    """Generate player_boat.glb: warm golden-orange wooden skiff with amber glowing lantern dome."""
    reset_scene()
    hull_mat = create_material("PlayerHullMat", "#c97d2f", roughness=0.62, metallic=0.05)
    gunwale_mat = create_material("PlayerGunwaleMat", "#5b3419", roughness=0.72, metallic=0.02)
    inner_mat = create_material("PlayerInteriorMat", "#704220", roughness=0.80, metallic=0.0)
    thwart_mat = create_material("PlayerThwartMat", "#9c5c24", roughness=0.68, metallic=0.0)
    lantern_mat = create_material(
        "PlayerLanternMat",
        "#ffd25a",
        roughness=0.18,
        metallic=0.0,
        emission_hex="#ffd25a",
        emission_strength=4.6,
    )
    bow_light_mat = create_material(
        "PlayerBowLightMat",
        "#ffe38e",
        roughness=0.15,
        metallic=0.0,
        emission_hex="#ffd970",
        emission_strength=3.8,
    )

    objs = build_lofted_hull_shell(
        name="PlayerBoat",
        half_len=0.675,  # ~1.35m total length (bow at Blender +Y -> Godot -Z)
        max_half_width=0.34,  # ~0.68m total width
        deck_z=0.11,
        gunwale_z=0.26,
        wall_thickness=0.048,
        bow_sharpness=1.75,
        stern_width_ratio=0.68,
        sheer_bow_lift=0.06,
        hull_mat=hull_mat,
        gunwale_mat=gunwale_mat,
        inner_mat=inner_mat,
    )

    # Interior wooden cross-thwarts / ribs.
    bm_tw = bmesh.new()
    for t_pos in (0.20, 0.42, 0.66, 0.80):
        hw, y = make_boat_profile_xy(t_pos, 0.675, 0.34, 1.75, 0.68)
        span = max(0.14, (hw - 0.045) * 1.92)
        bmesh.ops.create_cube(
            bm_tw,
            size=1.0,
            matrix=Matrix.Translation((0.0, y, 0.195))
            @ Matrix.Diagonal((span, 0.09 if t_pos in (0.20, 0.66) else 0.045, 0.035, 1.0)),
        )
    # Small raised bow deck cap inside prow.
    bmesh.ops.create_cube(
        bm_tw,
        size=1.0,
        matrix=Matrix.Translation((0.0, 0.56, 0.245))
        @ Matrix.Diagonal((0.20, 0.18, 0.035, 1.0)),
    )
    assign_box_uv(bm_tw, scale=2.0)
    objs.append(create_mesh_object("PlayerBoat_Thwarts", bm_tw, thwart_mat, smooth=False))

    # Bright warm golden-amber glowing center lantern / driver dome (~0.42m max top).
    bm_ring = bmesh.new()
    bmesh.ops.create_cone(
        bm_ring,
        cap_ends=True,
        cap_tris=False,
        segments=20,
        radius1=0.17,
        radius2=0.16,
        depth=0.08,
        matrix=Matrix.Translation((0.0, -0.02, 0.19)),
    )
    assign_box_uv(bm_ring, scale=2.0)
    objs.append(create_mesh_object("PlayerBoat_LanternBase", bm_ring, gunwale_mat, smooth=True))

    bm_dome = bmesh.new()
    bmesh.ops.create_uvsphere(
        bm_dome,
        u_segments=20,
        v_segments=12,
        radius=0.145,
        matrix=Matrix.Translation((0.0, -0.02, 0.275)) @ Matrix.Diagonal((1.0, 1.12, 1.0, 1.0)),
    )
    # Clip bottom smoothly below base collar.
    for v in bm_dome.verts:
        if v.co.z < 0.20:
            v.co.z = 0.20
    assign_box_uv(bm_dome, scale=2.0)
    objs.append(create_mesh_object("PlayerBoat_LanternDome", bm_dome, lantern_mat, smooth=True))

    # Tiny warm bow light right on the prow pointing toward +Y (Godot -Z).
    bm_bow = bmesh.new()
    bmesh.ops.create_uvsphere(
        bm_bow,
        u_segments=14,
        v_segments=10,
        radius=0.042,
        matrix=Matrix.Translation((0.0, 0.59, 0.305)),
    )
    assign_box_uv(bm_bow, scale=4.0)
    objs.append(create_mesh_object("PlayerBoat_BowLight", bm_bow, bow_light_mat, smooth=True))

    return export_selected_glb(objs, "player_boat.glb")


def generate_hunter_boat() -> Dict[str, object]:
    """Generate hunter_boat.glb: dark armored patrol hull with twin crimson bow headlights."""
    reset_scene()
    hull_mat = create_material("HunterHullMat", "#1b2029", roughness=0.44, metallic=0.55)
    trim_mat = create_material("HunterTrimMat", "#0f1218", roughness=0.38, metallic=0.68)
    inner_mat = create_material("HunterDeckMat", "#252b36", roughness=0.52, metallic=0.42)
    cockpit_glow_mat = create_material(
        "HunterCockpitGlowMat",
        "#7d1410",
        roughness=0.28,
        metallic=0.0,
        emission_hex="#a61912",
        emission_strength=1.9,
    )
    headlight_mat = create_material(
        "HunterHeadlightMat",
        "#ff2818",
        roughness=0.12,
        metallic=0.0,
        emission_hex="#ff2818",
        emission_strength=6.5,
    )

    objs = build_lofted_hull_shell(
        name="HunterBoat",
        half_len=0.775,  # ~1.55m total length (bow at Blender +Y -> Godot -Z)
        max_half_width=0.36,  # ~0.72m total width
        deck_z=0.16,
        gunwale_z=0.31,
        wall_thickness=0.055,
        bow_sharpness=1.55,
        stern_width_ratio=0.78,
        sheer_bow_lift=0.05,
        hull_mat=hull_mat,
        gunwale_mat=trim_mat,
        inner_mat=inner_mat,
    )

    # Ribbed armored deck cross-plates & low sloped forward superstructure.
    bm_ribs = bmesh.new()
    for t_pos in (0.14, 0.28, 0.42, 0.56, 0.70, 0.82):
        hw, y = make_boat_profile_xy(t_pos, 0.775, 0.36, 1.55, 0.78)
        span = max(0.16, (hw - 0.05) * 1.92)
        bmesh.ops.create_cube(
            bm_ribs,
            size=1.0,
            matrix=Matrix.Translation((0.0, y, 0.265)) @ Matrix.Diagonal((span, 0.06, 0.045, 1.0)),
        )
    # Armored cockpit shroud with central recessed crimson visor bay (total height <= 0.48m).
    bmesh.ops.create_cube(
        bm_ribs,
        size=1.0,
        matrix=Matrix.Translation((0.0, -0.05, 0.355)) @ Matrix.Diagonal((0.36, 0.56, 0.14, 1.0)),
    )
    # Raised twin armor rails along cockpit flanks.
    for side in (-1.0, 1.0):
        bmesh.ops.create_cube(
            bm_ribs,
            size=1.0,
            matrix=Matrix.Translation((side * 0.20, -0.04, 0.39)) @ Matrix.Diagonal((0.08, 0.72, 0.16, 1.0)),
        )
        # Rear engine pods at stern (-Y).
        bmesh.ops.create_cube(
            bm_ribs,
            size=1.0,
            matrix=Matrix.Translation((side * 0.18, -0.68, 0.30)) @ Matrix.Diagonal((0.12, 0.16, 0.15, 1.0)),
        )
    assign_box_uv(bm_ribs, scale=1.8)
    objs.append(create_mesh_object("HunterBoat_Armor", bm_ribs, trim_mat, smooth=False))

    # Subtle dark-red interior cockpit glow strip (clearly visible from top-down).
    bm_glow = bmesh.new()
    bmesh.ops.create_cube(
        bm_glow,
        size=1.0,
        matrix=Matrix.Translation((0.0, -0.05, 0.435)) @ Matrix.Diagonal((0.18, 0.34, 0.032, 1.0)),
    )
    # Narrow forward red slit.
    bmesh.ops.create_cube(
        bm_glow,
        size=1.0,
        matrix=Matrix.Translation((0.0, 0.25, 0.37)) @ Matrix.Diagonal((0.20, 0.05, 0.045, 1.0)),
    )
    assign_box_uv(bm_glow, scale=2.0)
    objs.append(create_mesh_object("HunterBoat_CockpitGlow", bm_glow, cockpit_glow_mat, smooth=False))

    # TWO bright glowing crimson bow headlights symmetrically at the prow (+Y -> Godot -Z).
    bm_hl = bmesh.new()
    bm_hs = bmesh.new()
    for side in (-1.0, 1.0):
        # Dark housing bezel
        bmesh.ops.create_cone(
            bm_hs,
            cap_ends=True,
            cap_tris=False,
            segments=14,
            radius1=0.068,
            radius2=0.060,
            depth=0.11,
            matrix=Matrix.Translation((side * 0.125, 0.565, 0.36)) @ Matrix.Rotation(math.radians(-90.0), 4, "X"),
        )
        # Bright glowing crimson lens (protrudes slightly & upward visible for top-down shot)
        bmesh.ops.create_uvsphere(
            bm_hl,
            u_segments=16,
            v_segments=12,
            radius=0.058,
            matrix=Matrix.Translation((side * 0.125, 0.605, 0.368)) @ Matrix.Diagonal((1.05, 1.22, 0.95, 1.0)),
        )
    assign_box_uv(bm_hs, scale=3.0)
    assign_box_uv(bm_hl, scale=3.0)
    objs.append(create_mesh_object("HunterBoat_HeadlightHousings", bm_hs, trim_mat, smooth=True))
    objs.append(create_mesh_object("HunterBoat_Headlights", bm_hl, headlight_mat, smooth=True))

    return export_selected_glb(objs, "hunter_boat.glb")


def build_wall_cube(wall_h: float, wall_mat: bpy.types.Material, name: str) -> bpy.types.Object:
    """Create a 2.0x2.0m wall block from Z=0 to Z=wall_h with bottom-to-top UV alignment."""
    bm = bmesh.new()
    uv_layer = bm.loops.layers.uv.verify()
    hw = 1.0

    # Vertical sides only (bottom sits on water; top covered by roof).
    corners_bot = [
        bm.verts.new((-hw, -hw, 0.0)),
        bm.verts.new((hw, -hw, 0.0)),
        bm.verts.new((hw, hw, 0.0)),
        bm.verts.new((-hw, hw, 0.0)),
    ]
    corners_top = [
        bm.verts.new((-hw, -hw, wall_h)),
        bm.verts.new((hw, -hw, wall_h)),
        bm.verts.new((hw, hw, wall_h)),
        bm.verts.new((-hw, hw, wall_h)),
    ]

    for i in range(4):
        ni = (i + 1) % 4
        f = bm.faces.new((corners_bot[i], corners_bot[ni], corners_top[ni], corners_top[i]))
        f.normal_update()
        # Outward side normal points away from building center (0, 0) in XY.
        cx = (corners_bot[i].co.x + corners_bot[ni].co.x) * 0.5
        cy = (corners_bot[i].co.y + corners_bot[ni].co.y) * 0.5
        if f.normal.dot(Vector((cx, cy, 0.0))) < 0.0:
            f.normal_flip()
            f.normal_update()
        # U goes 0..1 horizontally per 2.0m tile; V goes 0 (waterline) to 1 (cornice).
        pos_uv = {
            tuple(round(c, 5) for c in corners_bot[i].co): (0.0, 0.0),
            tuple(round(c, 5) for c in corners_bot[ni].co): (1.0, 0.0),
            tuple(round(c, 5) for c in corners_top[ni].co): (1.0, 1.0),
            tuple(round(c, 5) for c in corners_top[i].co): (0.0, 1.0),
        }
        for loop in f.loops:
            key = tuple(round(c, 5) for c in loop.vert.co)
            loop[uv_layer].uv = pos_uv[key]

    # Also cap bottom for clean shadow casting near waterline (normal facing -Z Blender).
    f_bot = bm.faces.new((corners_bot[3], corners_bot[2], corners_bot[1], corners_bot[0]))
    f_bot.normal_update()
    if f_bot.normal.z > 0.0:
        f_bot.normal_flip()
    for loop in f_bot.loops:
        loop[uv_layer].uv = (0.5, 0.05)

    return create_mesh_object(name, bm, wall_mat, smooth=False, recalc_normals=False)


def add_quad_with_uv(
    bm: bmesh.types.BMesh,
    uv_layer,
    pts: Sequence[Tuple[float, float, float]],
    uvs: Sequence[Tuple[float, float]],
    expected_normal: Tuple[float, float, float] | None = None,
) -> None:
    """Add a quad or triangle face to BMesh with explicit UV coordinates and outward normal."""
    verts = [bm.verts.new(p) for p in pts]
    face = bm.faces.new(verts)
    face.normal_update()
    if expected_normal is not None and face.normal.dot(Vector(expected_normal)) < 0.0:
        face.normal_flip()
        face.normal_update()
    pos_to_uv = {tuple(round(c, 5) for c in p): uv for p, uv in zip(pts, uvs)}
    for loop in face.loops:
        key = tuple(round(c, 5) for c in loop.vert.co)
        loop[uv_layer].uv = pos_to_uv[key]


def generate_building_gable(axis: str, filename: str) -> Dict[str, object]:
    """Generate a 2.0x2.0m gable building with ridge along 'X' (horizontal) or 'Y' (Godot Z)."""
    reset_scene()
    wall_mat = create_material("WallMat", "#73706a", roughness=0.90, metallic=0.0)
    roof_mat = create_material("RoofMat", "#8a8d96", roughness=0.80, metallic=0.05)
    ridge_mat = create_material("RidgeCapMat", "#1b1f27", roughness=0.68, metallic=0.18)

    wall_h = 1.35
    eave_z = 1.30
    ridge_z = 1.92
    eave_overhang = 1.06
    flush_half = 1.00

    objs: List[bpy.types.Object] = []
    wall_obj = build_wall_cube(wall_h, wall_mat, "Building_Walls")

    # Add triangular gable end walls into a separate wall piece joined with walls.
    bm_gable = bmesh.new()
    uv_g = bm_gable.loops.layers.uv.verify()
    if axis == "X":
        for sx in (-flush_half, flush_half):
            if sx > 0:
                pts = [(sx, -flush_half, wall_h), (sx, flush_half, wall_h), (sx, 0.0, ridge_z)]
            else:
                pts = [(sx, flush_half, wall_h), (sx, -flush_half, wall_h), (sx, 0.0, ridge_z)]
            add_quad_with_uv(
                bm_gable, uv_g, pts,
                [(0.0, 0.65), (1.0, 0.65), (0.5, 0.96)],
                expected_normal=(1.0 if sx > 0 else -1.0, 0.0, 0.0),
            )
    else:
        for sy in (-flush_half, flush_half):
            if sy < 0:
                pts = [(-flush_half, sy, wall_h), (flush_half, sy, wall_h), (0.0, sy, ridge_z)]
            else:
                pts = [(flush_half, sy, wall_h), (-flush_half, sy, wall_h), (0.0, sy, ridge_z)]
            add_quad_with_uv(
                bm_gable, uv_g, pts,
                [(0.0, 0.65), (1.0, 0.65), (0.5, 0.96)],
                expected_normal=(0.0, 1.0 if sy > 0 else -1.0, 0.0),
            )

    # Merge gable triangles directly into Building_Walls so WallMat is on one clean mesh.
    gable_obj = create_mesh_object("Building_Gables", bm_gable, wall_mat, smooth=False, recalc_normals=False)
    bpy.ops.object.select_all(action="DESELECT")
    wall_obj.select_set(True)
    gable_obj.select_set(True)
    bpy.context.view_layer.objects.active = wall_obj
    bpy.ops.object.join()
    objs.append(wall_obj)

    # Pitched roof slab with slight thickness and clean horizontal shingle course UVs.
    bm_roof = bmesh.new()
    uv_r = bm_roof.loops.layers.uv.verify()
    thick = 0.045

    if axis == "X":
        # South slope (facing Blender -Y -> Godot +Z, tilted upward +Z)
        add_quad_with_uv(
            bm_roof,
            uv_r,
            [(-flush_half, -eave_overhang, eave_z + thick), (flush_half, -eave_overhang, eave_z + thick),
             (flush_half, 0.0, ridge_z + thick), (-flush_half, 0.0, ridge_z + thick)],
            [(0.0, 0.0), (1.0, 0.0), (1.0, 0.65), (0.0, 0.65)],
            expected_normal=(0.0, -0.5, 1.0),
        )
        # North slope (facing Blender +Y -> Godot -Z, tilted upward +Z)
        add_quad_with_uv(
            bm_roof,
            uv_r,
            [(flush_half, eave_overhang, eave_z + thick), (-flush_half, eave_overhang, eave_z + thick),
             (-flush_half, 0.0, ridge_z + thick), (flush_half, 0.0, ridge_z + thick)],
            [(0.0, 0.0), (1.0, 0.0), (1.0, 0.65), (0.0, 0.65)],
            expected_normal=(0.0, 0.5, 1.0),
        )
        # Underside soffits so eaves look solid from low angles (normal pointing downward -Z).
        add_quad_with_uv(
            bm_roof,
            uv_r,
            [(flush_half, -eave_overhang, eave_z), (-flush_half, -eave_overhang, eave_z),
             (-flush_half, 0.0, ridge_z), (flush_half, 0.0, ridge_z)],
            [(0.0, 0.0), (1.0, 0.0), (1.0, 0.65), (0.0, 0.65)],
            expected_normal=(0.0, 0.5, -1.0),
        )
        add_quad_with_uv(
            bm_roof,
            uv_r,
            [(-flush_half, eave_overhang, eave_z), (flush_half, eave_overhang, eave_z),
             (flush_half, 0.0, ridge_z), (-flush_half, 0.0, ridge_z)],
            [(0.0, 0.0), (1.0, 0.0), (1.0, 0.65), (0.0, 0.65)],
            expected_normal=(0.0, -0.5, -1.0),
        )
        # Eave fascia edges.
        add_quad_with_uv(
            bm_roof,
            uv_r,
            [(-flush_half, -eave_overhang, eave_z), (flush_half, -eave_overhang, eave_z),
             (flush_half, -eave_overhang, eave_z + thick), (-flush_half, -eave_overhang, eave_z + thick)],
            [(0.0, 0.0), (1.0, 0.0), (1.0, 0.08), (0.0, 0.08)],
            expected_normal=(0.0, -1.0, 0.0),
        )
        add_quad_with_uv(
            bm_roof,
            uv_r,
            [(flush_half, eave_overhang, eave_z), (-flush_half, eave_overhang, eave_z),
             (-flush_half, eave_overhang, eave_z + thick), (flush_half, eave_overhang, eave_z + thick)],
            [(0.0, 0.0), (1.0, 0.0), (1.0, 0.08), (0.0, 0.08)],
            expected_normal=(0.0, 1.0, 0.0),
        )
        # Gable roof end thickness edges.
        for sx in (-flush_half, flush_half):
            out_x = 1.0 if sx > 0 else -1.0
            add_quad_with_uv(
                bm_roof, uv_r,
                [(sx, -eave_overhang, eave_z), (sx, 0.0, ridge_z), (sx, 0.0, ridge_z + thick), (sx, -eave_overhang, eave_z + thick)],
                [(0.0, 0.0), (0.65, 0.0), (0.65, 0.06), (0.0, 0.06)],
                expected_normal=(out_x, 0.0, 0.0),
            )
            add_quad_with_uv(
                bm_roof, uv_r,
                [(sx, 0.0, ridge_z), (sx, eave_overhang, eave_z), (sx, eave_overhang, eave_z + thick), (sx, 0.0, ridge_z + thick)],
                [(0.0, 0.0), (0.65, 0.0), (0.65, 0.06), (0.0, 0.06)],
                expected_normal=(out_x, 0.0, 0.0),
            )
    else:
        # West slope (facing Blender -X, tilted upward +Z)
        add_quad_with_uv(
            bm_roof,
            uv_r,
            [(-eave_overhang, flush_half, eave_z + thick), (-eave_overhang, -flush_half, eave_z + thick),
             (0.0, -flush_half, ridge_z + thick), (0.0, flush_half, ridge_z + thick)],
            [(0.0, 0.0), (1.0, 0.0), (1.0, 0.65), (0.0, 0.65)],
            expected_normal=(-0.5, 0.0, 1.0),
        )
        # East slope (facing Blender +X, tilted upward +Z)
        add_quad_with_uv(
            bm_roof,
            uv_r,
            [(eave_overhang, -flush_half, eave_z + thick), (eave_overhang, flush_half, eave_z + thick),
             (0.0, flush_half, ridge_z + thick), (0.0, -flush_half, ridge_z + thick)],
            [(0.0, 0.0), (1.0, 0.0), (1.0, 0.65), (0.0, 0.65)],
            expected_normal=(0.5, 0.0, 1.0),
        )
        # Underside soffits (normal pointing downward -Z).
        add_quad_with_uv(
            bm_roof,
            uv_r,
            [(-eave_overhang, -flush_half, eave_z), (-eave_overhang, flush_half, eave_z),
             (0.0, flush_half, ridge_z), (0.0, -flush_half, ridge_z)],
            [(0.0, 0.0), (1.0, 0.0), (1.0, 0.65), (0.0, 0.65)],
            expected_normal=(0.5, 0.0, -1.0),
        )
        add_quad_with_uv(
            bm_roof,
            uv_r,
            [(eave_overhang, flush_half, eave_z), (eave_overhang, -flush_half, eave_z),
             (0.0, -flush_half, ridge_z), (0.0, flush_half, ridge_z)],
            [(0.0, 0.0), (1.0, 0.0), (1.0, 0.65), (0.0, 0.65)],
            expected_normal=(-0.5, 0.0, -1.0),
        )
        # Eave fascia edges.
        add_quad_with_uv(
            bm_roof,
            uv_r,
            [(-eave_overhang, flush_half, eave_z), (-eave_overhang, -flush_half, eave_z),
             (-eave_overhang, -flush_half, eave_z + thick), (-eave_overhang, flush_half, eave_z + thick)],
            [(0.0, 0.0), (1.0, 0.0), (1.0, 0.08), (0.0, 0.08)],
            expected_normal=(-1.0, 0.0, 0.0),
        )
        add_quad_with_uv(
            bm_roof,
            uv_r,
            [(eave_overhang, -flush_half, eave_z), (eave_overhang, flush_half, eave_z),
             (eave_overhang, flush_half, eave_z + thick), (eave_overhang, -flush_half, eave_z + thick)],
            [(0.0, 0.0), (1.0, 0.0), (1.0, 0.08), (0.0, 0.08)],
            expected_normal=(1.0, 0.0, 0.0),
        )
        for sy in (-flush_half, flush_half):
            out_y = 1.0 if sy > 0 else -1.0
            add_quad_with_uv(
                bm_roof, uv_r,
                [(-eave_overhang, sy, eave_z), (0.0, sy, ridge_z), (0.0, sy, ridge_z + thick), (-eave_overhang, sy, eave_z + thick)],
                [(0.0, 0.0), (0.65, 0.0), (0.65, 0.06), (0.0, 0.06)],
                expected_normal=(0.0, out_y, 0.0),
            )
            add_quad_with_uv(
                bm_roof, uv_r,
                [(0.0, sy, ridge_z), (eave_overhang, sy, eave_z), (eave_overhang, sy, eave_z + thick), (0.0, sy, ridge_z + thick)],
                [(0.0, 0.0), (0.65, 0.0), (0.65, 0.06), (0.0, 0.06)],
                expected_normal=(0.0, out_y, 0.0),
            )

    roof_obj = create_mesh_object("Building_Roof", bm_roof, roof_mat, smooth=False, recalc_normals=False)
    objs.append(roof_obj)

    # Dark roof ridge cap beam along crest (separate RidgeCapMat so RoofMat stays cleanly tintable).
    bm_cap = bmesh.new()
    if axis == "X":
        bmesh.ops.create_cube(
            bm_cap,
            size=1.0,
            matrix=Matrix.Translation((0.0, 0.0, ridge_z + thick + 0.015))
            @ Matrix.Diagonal((2.0, 0.11, 0.06, 1.0)),
        )
    else:
        bmesh.ops.create_cube(
            bm_cap,
            size=1.0,
            matrix=Matrix.Translation((0.0, 0.0, ridge_z + thick + 0.015))
            @ Matrix.Diagonal((0.11, 2.0, 0.06, 1.0)),
        )
    assign_box_uv(bm_cap, scale=1.0)
    objs.append(create_mesh_object("Building_RidgeCap", bm_cap, ridge_mat, smooth=False))

    return export_selected_glb(objs, filename)


def generate_building_hip() -> Dict[str, object]:
    """Generate building_roof_hip.glb: 2.0x2.0m building with 4-sided hipped roof."""
    reset_scene()
    wall_mat = create_material("WallMat", "#73706a", roughness=0.90, metallic=0.0)
    roof_mat = create_material("RoofMat", "#8a8d96", roughness=0.80, metallic=0.05)
    ridge_mat = create_material("RidgeCapMat", "#1b1f27", roughness=0.68, metallic=0.18)

    wall_h = 1.35
    eave_z = 1.30
    peak_z = 1.92
    eave = 1.06
    thick = 0.045

    objs: List[bpy.types.Object] = []
    objs.append(build_wall_cube(wall_h, wall_mat, "Building_Walls"))

    bm_roof = bmesh.new()
    uv_r = bm_roof.loops.layers.uv.verify()
    apex_top = (0.0, 0.0, peak_z + thick)
    apex_bot = (0.0, 0.0, peak_z)

    corners_top = [
        (-eave, -eave, eave_z + thick),
        (eave, -eave, eave_z + thick),
        (eave, eave, eave_z + thick),
        (-eave, eave, eave_z + thick),
    ]
    corners_bot = [
        (-eave, -eave, eave_z),
        (eave, -eave, eave_z),
        (eave, eave, eave_z),
        (-eave, eave, eave_z),
    ]

    for i in range(4):
        ni = (i + 1) % 4
        mx = (corners_top[i][0] + corners_top[ni][0]) * 0.5
        my = (corners_top[i][1] + corners_top[ni][1]) * 0.5
        # Top sloped hip triangle: U along horizontal eave edge, V up to apex, outward normal +Z.
        add_quad_with_uv(
            bm_roof, uv_r,
            [corners_top[i], corners_top[ni], apex_top],
            [(0.0, 0.0), (1.0, 0.0), (0.5, 0.72)],
            expected_normal=(mx * 0.45, my * 0.45, 1.0),
        )
        # Soffit underside triangle (normal -Z).
        add_quad_with_uv(
            bm_roof, uv_r,
            [corners_bot[ni], corners_bot[i], apex_bot],
            [(1.0, 0.0), (0.0, 0.0), (0.5, 0.72)],
            expected_normal=(-mx * 0.45, -my * 0.45, -1.0),
        )
        # Fascia rim edge pointing outward along XY.
        add_quad_with_uv(
            bm_roof,
            uv_r,
            [corners_bot[i], corners_bot[ni], corners_top[ni], corners_top[i]],
            [(0.0, 0.0), (1.0, 0.0), (1.0, 0.08), (0.0, 0.08)],
            expected_normal=(mx, my, 0.0),
        )

    objs.append(create_mesh_object("Building_Roof", bm_roof, roof_mat, smooth=False, recalc_normals=False))

    # Small dark apex cap finial and subtle hip seam ribs.
    bm_cap = bmesh.new()
    bmesh.ops.create_cube(
        bm_cap,
        size=1.0,
        matrix=Matrix.Translation((0.0, 0.0, peak_z + thick + 0.015)) @ Matrix.Diagonal((0.14, 0.14, 0.055, 1.0)),
    )
    assign_box_uv(bm_cap, scale=1.0)
    objs.append(create_mesh_object("Building_RidgeCap", bm_cap, ridge_mat, smooth=False))

    return export_selected_glb(objs, "building_roof_hip.glb")


def generate_chimney_cluster() -> Dict[str, object]:
    """Generate chimney_cluster.glb: rustic dark-brick chimney pair (~0.32x0.32x0.42m)."""
    reset_scene()
    brick_mat = create_material("ChimneyBrickMat", "#4f342c", roughness=0.90, metallic=0.0)
    cap_mat = create_material("ChimneyCapMat", "#2a282c", roughness=0.78, metallic=0.08)
    flue_mat = create_material("ChimneyFlueMat", "#0b0a0d", roughness=0.98, metallic=0.0)

    bm_brick = bmesh.new()
    bm_cap = bmesh.new()
    bm_flue = bmesh.new()

    specs = [
        # (cx, cy, width, depth, height)
        (-0.068, -0.045, 0.145, 0.145, 0.42),
        (0.072, 0.055, 0.132, 0.132, 0.35),
    ]
    for cx, cy, w, d, h in specs:
        # Main brick shaft
        bmesh.ops.create_cube(
            bm_brick,
            size=1.0,
            matrix=Matrix.Translation((cx, cy, h * 0.5)) @ Matrix.Diagonal((w, d, h, 1.0)),
        )
        # Slightly wider stone/slate collar ring near top
        bmesh.ops.create_cube(
            bm_cap,
            size=1.0,
            matrix=Matrix.Translation((cx, cy, h - 0.025)) @ Matrix.Diagonal((w + 0.032, d + 0.032, 0.05, 1.0)),
        )
        # Outer rim walls above collar creating genuine recessed flue opening
        rim_h = 0.03
        wall_t = 0.026
        inner_w = w - 2.0 * wall_t
        inner_d = d - 2.0 * wall_t
        bmesh.ops.create_cube(
            bm_cap, size=1.0,
            matrix=Matrix.Translation((cx, cy - (d - wall_t) * 0.5, h + rim_h * 0.5 - 0.005))
            @ Matrix.Diagonal((w, wall_t, rim_h, 1.0)),
        )
        bmesh.ops.create_cube(
            bm_cap, size=1.0,
            matrix=Matrix.Translation((cx, cy + (d - wall_t) * 0.5, h + rim_h * 0.5 - 0.005))
            @ Matrix.Diagonal((w, wall_t, rim_h, 1.0)),
        )
        bmesh.ops.create_cube(
            bm_cap, size=1.0,
            matrix=Matrix.Translation((cx - (w - wall_t) * 0.5, cy, h + rim_h * 0.5 - 0.005))
            @ Matrix.Diagonal((wall_t, inner_d, rim_h, 1.0)),
        )
        bmesh.ops.create_cube(
            bm_cap, size=1.0,
            matrix=Matrix.Translation((cx + (w - wall_t) * 0.5, cy, h + rim_h * 0.5 - 0.005))
            @ Matrix.Diagonal((wall_t, inner_d, rim_h, 1.0)),
        )
        # Recessed dark soot flue floor slightly below rim top
        bmesh.ops.create_cube(
            bm_flue, size=1.0,
            matrix=Matrix.Translation((cx, cy, h - 0.005)) @ Matrix.Diagonal((inner_w, inner_d, 0.018, 1.0)),
        )

    assign_box_uv(bm_brick, scale=2.5)
    assign_box_uv(bm_cap, scale=2.5)
    assign_box_uv(bm_flue, scale=2.5)
    objs = [
        create_mesh_object("Chimney_Brick", bm_brick, brick_mat, smooth=False),
        create_mesh_object("Chimney_Caps", bm_cap, cap_mat, smooth=False),
        create_mesh_object("Chimney_Flues", bm_flue, flue_mat, smooth=False),
    ]
    return export_selected_glb(objs, "chimney_cluster.glb")


def generate_skylight() -> Dict[str, object]:
    """Generate skylight.glb: inset roof skylight (~0.34x0.34x0.08m) with glowing amber pane."""
    reset_scene()
    frame_mat = create_material("SkylightFrameMat", "#1d222c", roughness=0.52, metallic=0.45)
    glass_mat = create_material(
        "SkylightGlassMat",
        "#ffd46b",
        roughness=0.14,
        metallic=0.0,
        emission_hex="#ffd46b",
        emission_strength=4.5,
    )

    outer = 0.34
    frame_t = 0.042
    h = 0.08
    inner = outer - 2.0 * frame_t

    bm_frame = bmesh.new()
    # 4 perimeter frame rails forming a crisp hollow housing
    bmesh.ops.create_cube(
        bm_frame, size=1.0,
        matrix=Matrix.Translation((0.0, -(outer - frame_t) * 0.5, h * 0.5))
        @ Matrix.Diagonal((outer, frame_t, h, 1.0)),
    )
    bmesh.ops.create_cube(
        bm_frame, size=1.0,
        matrix=Matrix.Translation((0.0, (outer - frame_t) * 0.5, h * 0.5))
        @ Matrix.Diagonal((outer, frame_t, h, 1.0)),
    )
    bmesh.ops.create_cube(
        bm_frame, size=1.0,
        matrix=Matrix.Translation((-(outer - frame_t) * 0.5, 0.0, h * 0.5))
        @ Matrix.Diagonal((frame_t, inner, h, 1.0)),
    )
    bmesh.ops.create_cube(
        bm_frame, size=1.0,
        matrix=Matrix.Translation(((outer - frame_t) * 0.5, 0.0, h * 0.5))
        @ Matrix.Diagonal((frame_t, inner, h, 1.0)),
    )
    assign_box_uv(bm_frame, scale=2.0)

    bm_glass = bmesh.new()
    bmesh.ops.create_cube(
        bm_glass, size=1.0,
        matrix=Matrix.Translation((0.0, 0.0, h * 0.58))
        @ Matrix.Diagonal((inner + 0.01, inner + 0.01, 0.025, 1.0)),
    )
    assign_box_uv(bm_glass, scale=2.0)

    objs = [
        create_mesh_object("Skylight_Frame", bm_frame, frame_mat, smooth=False),
        create_mesh_object("Skylight_Glass", bm_glass, glass_mat, smooth=False),
    ]
    return export_selected_glb(objs, "skylight.glb")


def generate_tree_cluster() -> Dict[str, object]:
    """Generate tree_cluster.glb: painterly multi-lobe muted green rounded tree canopy (~1.55x1.35m)."""
    reset_scene()
    trunk_mat = create_material("TreeTrunkMat", "#2d251e", roughness=0.92, metallic=0.0)
    pine_mat = create_material("TreeCanopyDeepMat", "#2d4330", roughness=0.88, metallic=0.0)
    moss_mat = create_material("TreeCanopyMidMat", "#3f5d3e", roughness=0.84, metallic=0.0)
    olive_mat = create_material("TreeCanopyLightMat", "#55774b", roughness=0.82, metallic=0.0)

    objs: List[bpy.types.Object] = []

    # Compact sturdy trunk resting cleanly on Y=0.0 waterline/courtyard ledge.
    bm_trunk = bmesh.new()
    bmesh.ops.create_cone(
        bm_trunk,
        cap_ends=True,
        cap_tris=False,
        segments=10,
        radius1=0.19,
        radius2=0.13,
        depth=0.58,
        matrix=Matrix.Translation((0.0, 0.0, 0.29)),
    )
    assign_box_uv(bm_trunk, scale=1.5)
    objs.append(create_mesh_object("Tree_Trunk", bm_trunk, trunk_mat, smooth=True))

    # 8 organically clustered lobes in 3 painterly muted green shades matching reference.
    rng = random.Random(42)
    lobes = [
        # (cx, cy, cz, rx, ry, rz, material)
        (0.00, 0.02, 0.86, 0.44, 0.42, 0.36, moss_mat),
        (-0.38, -0.18, 0.72, 0.36, 0.34, 0.30, pine_mat),
        (0.39, -0.14, 0.76, 0.35, 0.37, 0.31, pine_mat),
        (-0.26, 0.34, 0.80, 0.37, 0.35, 0.31, moss_mat),
        (0.28, 0.32, 0.88, 0.35, 0.33, 0.30, olive_mat),
        (-0.08, -0.35, 0.68, 0.34, 0.32, 0.28, pine_mat),
        (0.04, 0.06, 1.08, 0.32, 0.30, 0.27, olive_mat),
        (-0.32, 0.08, 0.96, 0.29, 0.27, 0.24, olive_mat),
    ]

    for idx, (cx, cy, cz, rx, ry, rz, mat) in enumerate(lobes):
        bm = bmesh.new()
        bmesh.ops.create_icosphere(
            bm,
            subdivisions=3,
            radius=1.0,
            matrix=Matrix.Translation((cx, cy, cz)) @ Matrix.Diagonal((rx, ry, rz, 1.0)),
        )
        # Gentle organic vertex displacement for soft hand-painted silhouette.
        for v in bm.verts:
            p = v.co
            n = (
                math.sin(p.x * 5.2 + idx * 1.7) * math.cos(p.y * 4.8 - idx * 0.9) * 0.032
                + math.sin(p.z * 6.0 + p.x * 3.1) * 0.018
            )
            direction = (p - Vector((cx, cy, cz))).normalized()
            v.co = p + direction * (n + rng.uniform(-0.008, 0.008))
            if v.co.z < 0.25:
                v.co.z = 0.25
        assign_box_uv(bm, scale=1.0)
        objs.append(create_mesh_object(f"Tree_Lobe_{idx}", bm, mat, smooth=True))

    return export_selected_glb(objs, "tree_cluster.glb")


# ---------------------------------------------------------------------------
# Seamless 512x512 procedural PNG texture generation (numpy + Blender Image)
# ---------------------------------------------------------------------------

def periodic_value_noise(size: int, freq_x: int, freq_y: int, rng: np.random.Generator) -> np.ndarray:
    """Generate seamless periodic bilinear-interpolated value noise in [0, 1]."""
    grid = rng.random((freq_y, freq_x), dtype=np.float32)
    ys = (np.arange(size, dtype=np.float32) / size) * freq_y
    xs = (np.arange(size, dtype=np.float32) / size) * freq_x
    yi = np.floor(ys).astype(np.int32) % freq_y
    xi = np.floor(xs).astype(np.int32) % freq_x
    yi1 = (yi + 1) % freq_y
    xi1 = (xi + 1) % freq_x
    yf = ys - np.floor(ys)
    xf = xs - np.floor(xs)
    # Smoothstep interpolation for softer organic gradients.
    yf = yf * yf * (3.0 - 2.0 * yf)
    xf = xf * xf * (3.0 - 2.0 * xf)

    c00 = grid[yi[:, None], xi[None, :]]
    c10 = grid[yi[:, None], xi1[None, :]]
    c01 = grid[yi1[:, None], xi[None, :]]
    c11 = grid[yi1[:, None], xi1[None, :]]

    top = c00 * (1.0 - xf[None, :]) + c10 * xf[None, :]
    bot = c01 * (1.0 - xf[None, :]) + c11 * xf[None, :]
    return top * (1.0 - yf[:, None]) + bot * yf[:, None]


def periodic_fbm(
    size: int,
    octaves: Sequence[Tuple[int, int, float]],
    seed: int,
) -> np.ndarray:
    """Compute normalized seamless periodic fBM noise over (freq_x, freq_y, weight)."""
    rng = np.random.default_rng(seed)
    acc = np.zeros((size, size), dtype=np.float32)
    total_w = 0.0
    for fx, fy, w in octaves:
        acc += w * periodic_value_noise(size, fx, fy, rng)
        total_w += w
    return acc / max(1e-6, total_w)


def save_rgb_png(path: str, rgb: np.ndarray, colorspace: str = "sRGB") -> int:
    """Save an (H, W, 3) float32 array in [0, 1] (row 0 = bottom) as a PNG via Blender."""
    h, w, _ = rgb.shape
    rgba = np.ones((h, w, 4), dtype=np.float32)
    rgba[:, :, :3] = np.clip(rgb, 0.0, 1.0)

    img = bpy.data.images.new(name=os.path.basename(path), width=w, height=h, alpha=False)
    img.colorspace_settings.name = colorspace
    img.pixels.foreach_set(rgba.ravel())
    img.filepath_raw = path
    img.file_format = "PNG"
    img.save()
    bpy.data.images.remove(img)
    return os.path.getsize(path)


def generate_roof_shingle_textures(size: int = 512) -> List[Dict[str, object]]:
    """Generate seamless neutral tintable roof_shingles_albedo.png and roof_shingles_normal.png."""
    rng = np.random.default_rng(101)
    courses = 10
    cols = 8

    # Coordinate grids (row 0 = bottom = eave, row size-1 = top = ridge).
    row_f = (np.arange(size, dtype=np.float32) / size) * courses
    course_idx = np.floor(row_f).astype(np.int32) % courses
    v_in_course = (row_f - np.floor(row_f))[:, None]

    # Stagger every odd course by half a shingle width.
    col_offset = (course_idx % 2).astype(np.float32) * 0.5
    col_f = (np.arange(size, dtype=np.float32)[None, :] / size) * cols + col_offset[:, None]
    col_idx = np.floor(col_f).astype(np.int32) % cols
    u_in_tile = col_f - np.floor(col_f)

    # Per-shingle deterministic tonal & height variation.
    tile_tone = rng.uniform(-0.10, 0.10, size=(courses, cols)).astype(np.float32)
    tile_tilt = rng.uniform(-0.04, 0.04, size=(courses, cols)).astype(np.float32)
    per_tile_val = tile_tone[course_idx[:, None], col_idx]
    per_tile_h = tile_tilt[course_idx[:, None], col_idx]

    # Fine weathered grain + broader moss/soot patchiness.
    coarse_noise = periodic_fbm(size, [(4, 4, 0.5), (8, 8, 0.3), (16, 16, 0.2)], seed=202)
    fine_noise = periodic_fbm(size, [(32, 32, 0.5), (64, 64, 0.35), (128, 128, 0.15)], seed=303)

    # Heightfield: sloped overlapping shingle (low at top v=1 tucked under next course, proud at bottom v=0).
    height = 0.62 * (1.0 - v_in_course) + 0.18 * per_tile_h + 0.08 * (fine_noise - 0.5)
    # Recessed horizontal step shadow crease along bottom edge of each course.
    horiz_seam = np.clip(v_in_course / 0.11, 0.0, 1.0)
    # Recessed vertical joint seam between neighboring shingles.
    dist_edge_u = np.minimum(u_in_tile, 1.0 - u_in_tile)
    vert_seam = np.clip(dist_edge_u / 0.055, 0.0, 1.0)

    seam_mask = np.minimum(horiz_seam, vert_seam)
    height = height * (0.35 + 0.65 * seam_mask)

    # Neutral bright-ish weathered slate value (~0.65-0.84) so tinting in Godot stays rich.
    base_luma = (
        0.74
        + per_tile_val
        + (coarse_noise - 0.5) * 0.14
        + (fine_noise - 0.5) * 0.09
    )
    # Darken horizontal overlap shadows and vertical seams cleanly.
    course_shadow = 0.52 + 0.48 * np.clip(v_in_course / 0.16, 0.0, 1.0)
    joint_shadow = 0.62 + 0.38 * vert_seam
    luma = np.clip(base_luma * course_shadow * joint_shadow, 0.16, 0.96)

    # Subtle neutral warm-cool tint so it feels like weathered stone/slate before palette tint.
    albedo = np.stack([
        np.clip(luma * 1.01, 0.0, 1.0),
        np.clip(luma * 1.00, 0.0, 1.0),
        np.clip(luma * 0.98, 0.0, 1.0),
    ], axis=-1)

    # Tangent-space OpenGL normal map computed via periodic central differences.
    strength = 7.5
    dh_dx = (np.roll(height, -1, axis=1) - np.roll(height, 1, axis=1)) * 0.5 * strength
    dh_dy = (np.roll(height, -1, axis=0) - np.roll(height, 1, axis=0)) * 0.5 * strength
    nx = -dh_dx
    ny = -dh_dy
    nz = np.ones_like(height)
    inv_len = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz + 1e-8)
    normal_rgb = np.stack([
        (nx * inv_len) * 0.5 + 0.5,
        (ny * inv_len) * 0.5 + 0.5,
        (nz * inv_len) * 0.5 + 0.5,
    ], axis=-1)

    albedo_path = os.path.join(TEXTURES_DIR, "roof_shingles_albedo.png")
    normal_path = os.path.join(TEXTURES_DIR, "roof_shingles_normal.png")
    b_alb = save_rgb_png(albedo_path, albedo, colorspace="sRGB")
    b_nrm = save_rgb_png(normal_path, normal_rgb, colorspace="Non-Color")
    return [
        {"file": albedo_path, "bytes": b_alb, "resolution": f"{size}x{size}"},
        {"file": normal_path, "bytes": b_nrm, "resolution": f"{size}x{size}"},
    ]


def generate_facade_stucco_texture(size: int = 512) -> Dict[str, object]:
    """Generate facade_stucco_albedo.png: plaster wall with top cornice and damp waterline base."""
    v = (np.arange(size, dtype=np.float32) / (size - 1))[:, None]  # 0=waterline, 1=cornice

    stucco_broad = periodic_fbm(size, [(4, 4, 0.55), (8, 8, 0.30), (16, 16, 0.15)], seed=404)
    stucco_fine = periodic_fbm(size, [(32, 32, 0.5), (64, 64, 0.35), (128, 128, 0.15)], seed=505)
    # Vertical rain streak weathering (higher freq in X, lower freq in Y).
    rain_streaks = periodic_fbm(size, [(24, 3, 0.55), (48, 4, 0.30), (96, 6, 0.15)], seed=606)

    # Base muted gray-tan nocturnal stucco.
    base_r = 0.49 + (stucco_broad - 0.5) * 0.12 + (stucco_fine - 0.5) * 0.06 - (rain_streaks - 0.5) * 0.06
    base_g = 0.47 + (stucco_broad - 0.5) * 0.11 + (stucco_fine - 0.5) * 0.06 - (rain_streaks - 0.5) * 0.06
    base_b = 0.44 + (stucco_broad - 0.5) * 0.10 + (stucco_fine - 0.5) * 0.05 - (rain_streaks - 0.5) * 0.05

    # Damp darker waterline gradient near bottom (v = 0..0.32) with irregular noise edge.
    damp_edge = 0.25 + (stucco_broad - 0.5) * 0.12 + (rain_streaks - 0.5) * 0.06
    damp_t = np.clip((damp_edge - v) / 0.24, 0.0, 1.0)
    damp_mul_r = 1.0 - damp_t * 0.62
    damp_mul_g = 1.0 - damp_t * 0.56
    damp_mul_b = 1.0 - damp_t * 0.50

    r = base_r * damp_mul_r
    g = base_g * damp_mul_g
    b = base_b * damp_mul_b

    # Subtle dark horizontal waterline rim right at the water edge (v < 0.05).
    rim = np.clip((0.06 - v) / 0.06, 0.0, 1.0)
    r *= 1.0 - rim * 0.35
    g *= 1.0 - rim * 0.30
    b *= 1.0 - rim * 0.22

    # Crisp subtle belt molding band around mid-upper facade (v ~ 0.46-0.49).
    belt = np.exp(-((v - 0.475) / 0.015) ** 2)
    r = r * (1.0 - belt * 0.12) + belt * 0.04
    g = g * (1.0 - belt * 0.12) + belt * 0.04
    b = b * (1.0 - belt * 0.12) + belt * 0.04

    # Top cornice band & eaves drop shadow (v = 0.85..1.0).
    shadow_under_cornice = np.exp(-((v - 0.855) / 0.025) ** 2)
    r *= 1.0 - shadow_under_cornice * 0.42
    g *= 1.0 - shadow_under_cornice * 0.42
    b *= 1.0 - shadow_under_cornice * 0.40

    cornice_band = np.clip((v - 0.88) / 0.025, 0.0, 1.0)
    r = r * (1.0 - cornice_band) + cornice_band * (0.29 + (stucco_fine - 0.5) * 0.05)
    g = g * (1.0 - cornice_band) + cornice_band * (0.29 + (stucco_fine - 0.5) * 0.05)
    b = b * (1.0 - cornice_band) + cornice_band * (0.31 + (stucco_fine - 0.5) * 0.05)

    # Very top dark fascia crease.
    top_trim = np.clip((v - 0.96) / 0.025, 0.0, 1.0)
    r *= 1.0 - top_trim * 0.45
    g *= 1.0 - top_trim * 0.45
    b *= 1.0 - top_trim * 0.42

    rgb = np.stack([r, g, b], axis=-1)
    out_path = os.path.join(TEXTURES_DIR, "facade_stucco_albedo.png")
    b_size = save_rgb_png(out_path, rgb, colorspace="sRGB")
    return {"file": out_path, "bytes": b_size, "resolution": f"{size}x{size}"}


def generate_water_noise_texture(size: int = 512) -> Dict[str, object]:
    """Generate water_noise.png: seamless soft diagonal-friendly water caustic/wave noise."""
    xs = np.arange(size, dtype=np.float32)[None, :] / size
    ys = np.arange(size, dtype=np.float32)[:, None] / size

    # Periodic domain warp noise.
    warp_x = periodic_fbm(size, [(3, 3, 0.6), (6, 6, 0.4)], seed=707) - 0.5
    warp_y = periodic_fbm(size, [(3, 3, 0.6), (6, 6, 0.4)], seed=808) - 0.5
    detail = periodic_fbm(size, [(4, 4, 0.45), (8, 8, 0.30), (16, 16, 0.15), (32, 32, 0.10)], seed=909)

    # Seamless integer-cycle diagonal waves slanting bottom-left to top-right (/) like reference.
    phase1 = 2.0 * math.pi * (3.0 * xs - 3.0 * ys + 0.22 * warp_x)
    phase2 = 2.0 * math.pi * (5.0 * xs - 4.0 * ys + 0.18 * warp_y)
    phase3 = 2.0 * math.pi * (2.0 * xs + 1.0 * ys + 0.14 * warp_x)

    band1 = 0.5 + 0.5 * np.sin(phase1)
    band2 = 0.5 + 0.5 * np.sin(phase2 + 1.1)
    band3 = 0.5 + 0.5 * np.sin(phase3 + 2.3)

    # Soft caustic crests: raise softly so troughs remain broad dark navy and crests glow gently.
    waves = 0.50 * (band1 ** 1.45) + 0.30 * (band2 ** 1.35) + 0.20 * band3
    combined = np.clip(0.68 * waves + 0.32 * detail, 0.0, 1.0)

    # Subtle contrast shaping for rich moody water caustics.
    combined = np.clip((combined - 0.12) / 0.78, 0.0, 1.0)
    rgb = np.stack([combined, combined, combined], axis=-1)

    out_path = os.path.join(TEXTURES_DIR, "water_noise.png")
    b_size = save_rgb_png(out_path, rgb, colorspace="Non-Color")
    return {"file": out_path, "bytes": b_size, "resolution": f"{size}x{size}"}


def main() -> None:
    """Build and export all 8 glTF models and 4 seamless PNG textures."""
    ensure_directories()

    print("=== Generating 3D .glb Models ===")
    model_reports = [
        generate_player_boat(),
        generate_hunter_boat(),
        generate_building_gable("X", "building_roof_h.glb"),
        generate_building_gable("Y", "building_roof_v.glb"),
        generate_building_hip(),
        generate_chimney_cluster(),
        generate_skylight(),
        generate_tree_cluster(),
    ]
    for r in model_reports:
        sz = r["godot_size"]
        gmin = r["godot_min"]
        gmax = r["godot_max"]
        print(
            f"MODEL {os.path.basename(str(r['file']))} | {r['bytes']} bytes | "
            f"Godot size=({sz[0]:.3f}, {sz[1]:.3f}, {sz[2]:.3f})m | "
            f"min=({gmin[0]:.3f}, {gmin[1]:.3f}, {gmin[2]:.3f}) "
            f"max=({gmax[0]:.3f}, {gmax[1]:.3f}, {gmax[2]:.3f}) | "
            f"materials={r['materials']}"
        )

    print("=== Generating 512x512 Seamless PNG Textures ===")
    reset_scene()
    tex_reports = []
    tex_reports.extend(generate_roof_shingle_textures(512))
    tex_reports.append(generate_facade_stucco_texture(512))
    tex_reports.append(generate_water_noise_texture(512))
    for t in tex_reports:
        print(f"TEXTURE {os.path.basename(str(t['file']))} | {t['bytes']} bytes | {t['resolution']}")

    print("=== ASSET GENERATION COMPLETE ===")


if __name__ == "__main__":
    main()
