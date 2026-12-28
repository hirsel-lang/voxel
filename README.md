# hirsel.ai/voxel

Deterministic, zero-allocation destructible `32³` voxel engine in pure Hirsel.

## Modules

- `storage.hirsel`: `32³` chunks with homogeneous elision, `L0` occupancy bitset (`1024 × u32`), `L1/L2` OR pyramid, A1 `L1/L2` AND pyramid, materials, lazy 2-bit damage, deterministic `World`, and the bulk `world_box_has_solid` box query (one chunk lookup per touched chunk, empty bricks skipped through the OR pyramid).
- `carve.hirsel`: 12-byte `VoxelCarveCmd` records and per-voxel `DebrisSpawnCmd` records with an exact `u8` material ID; pure-integer sphere, box, brick-clear, masked brick-clear, and voxel-set edits, plus `world_fill_box`, the bulk filling counterpart of `carve_box` (mips and solid sides recomputed once per touched chunk).
- `history.hirsel` records bounded terrain changes and exact snapshot ticks for historical collision queries.
- `mesh.hirsel`: Zero-allocation `Simd[u64, 4]` binary greedy mesher with baked 4×2-bit AO, emitting packed `Quad8` (8 B) and `Quad4` (4 B) into `Bytes`.
- `queue.hirsel`: Per-chunk monotonic revision tracking, urgent/normal dual remesh queues, in-flight deduplication with redirty, and selective boundary neighbor propagation.
- `dda.hirsel`: Hierarchical Amanatides–Woo DDA with octant mirroring, bit-count skips, exact 128-bit rational tie-breaking, OR-pyramid skipping, and A1 AND-pyramid early-out.
- `air.hirsel`: A3 15-bit face-pair air connectivity via Kogge–Stone Z-column word-parallel flood, plus Tom Crawley's chunk visibility traversal BFS.
- `collapse.hirsel`: A2 bounded-depth Even–Shiloach brick support tree on `(brick, component)` pairs with 16-bit face-pattern intersection, a solver-counted work budget per `collapse_step` that suspends and resumes exactly, plain owned (`send`) solver state, and exact carve command emission (a whole-brick clear only when the brick empties, masked brick clears otherwise). Collapse emits one debris command per cleared voxel.
- `audio.hirsel`: A8 reverb probes (12–16 rays: mean hit distance and sky-escape fraction) and per-source material-weighted occlusion thickness reading only `L0` or the `AND` pyramid.
- `wire.hirsel`: 12-byte header + XOR-delta RLE + Raw Flate (level 1) chunk replication with fused zero-allocation RLE decode.
- `voxel.hirsel`: Top-level package helpers and deterministic SHA-256 state hashing.

## Querying a terrain revision

Start with `let mut history = new_terrain_history()` for a world at revision zero.
Stage one command before editing the world and commit it once afterwards.
Each commit advances the revision, including a no-op. A caller can clip its
edit within the inclusive `carve_cmd_voxel_bounds(cmd)`. Only actual material
changes enter the journal, including writes to and from air.

```hirsel
terrain_history_stage(mut history, grid, cmd)
let changed = apply_carve_cmd(mut grid, cmd)
terrain_history_commit(mut history, grid)

let hit = with_terrain_at(
    mut grid,
    history,
    revision,
    fn(past: World) -> RayHit noalloc {
        dda_raycast_ballistic(past, ray)
    },
)
```

The callback borrows a read-only `World`. Use the usual material, box, ray and
collision queries together. Voxel undoes later changes newest first and
replays them in order before returning, even when the callback returns
`Error`. The callback and cleanup of its result must be allocation-free
(`R: noalloc_drop`). A single-cell read can use `terrain_material_at(grid, history, revision,
x, y, z)` without an exclusive borrow. Both APIs return `None` during an edit
or outside the inclusive interval `[history.complete_from, history.revision]`.
An unavailable revision never invokes the callback.

Use the same world and journal every edit. Start a new history when replacing
chunks or loading a map. Materials, occupancy, solid sides and collision mips
reflect the requested revision. Chunk membership, chunk revision numbers,
damage and air connectivity stay current.

History uses fixed inline storage for 4096 changes and 4096 staged candidates.
Evicting even one change from revision `r` expires revisions below `r`.
Staging more than 4096 candidates makes the resulting revision the new
baseline. Carves stage solid cells in the bounding box, sets stage one cell.
The history operations allocate nothing. Pre-materialize chunks for allocation-free
edits with `apply_carve_cmd` as well.

Call `terrain_history_note_snapshot(mut history, tick, revision)` for each
sample. `terrain_revision_at(history, tick)` looks up that exact tick, which can
name a pending or expired revision. The first report wins for each of the
newest 64 distinct ticks. Reordered ticks are compared across `u32` wrap
within a half-range window. Wrapping the command revision to zero resets
both the journal and the tick samples.

## Meshing transparent materials

Materials start in the `Opaque` cull class. Call `material_set_cull_class` with
`Transparent` for each material ID that belongs in the transparent pass. The
setting affects meshing. The cells retain their occupancy, collision, structural
and acoustic behavior.

An opaque cell emits a face toward air or a transparent cell. A transparent cell
emits a face toward air. Two transparent cells hide their shared interface
regardless of material ID. The same rules apply at world chunk seams. Only opaque
cells contribute to ambient occlusion in either pass.

Create output with `mesh_output_new(max_opaque_quads, max_transparent_quads)`.
Both `mesh_chunk` and `mesh_world_chunk` fill `out.opaque_pass` and `out.transparent_pass`.
Each pass has the usual Quad8 and optional Quad4 bytes, six face buckets and
tight bounds. Pass the individual `MeshPass` to `mesh_face_aabb` or
`hash_mesh_into`. Existing all-opaque scenes keep the same opaque quad bytes,
bucket order and bounds. An all-opaque caller can give the transparent pass
zero capacity. If a pass runs out of capacity, meshing fails with
`mesh pass output capacity exceeded`. Both meshing entry points reuse the
preallocated buffers and support `bound bytes 0`.

Draw the opaque pass first and use your renderer's blending and ordering for
the transparent pass. The face buckets specify direction and preserve the
mesher's traversal order.

## Servicing structural collapse

Notify the solver with `collapse_notify_box_carved` or `collapse_notify_brick_carved` after cutting or adding voxels. An added voxel that shortens a structure's path to the ground lowers the support levels behind it, so longer spans hold from then on.

Call `collapse_edit_status(solver)` before changing terrain occupancy or materials and notifying the solver. `EditsAllowed` covers an idle solver and suspended support maintenance. `Finalizing` covers all detached-component processing, including calls with no output. Hold edits and notifications until finalization converges. Both phases can report `CollapseTickResult.suspended = true`.

Keep the same world and cluster limit while resuming finalization and drain each call's carve and debris outputs in order. If `output_full` is true, the next component is untouched. Resume with enough space for its whole output.

`DebrisSpawnCmd.cluster_occurrence` starts at 1 and increases once per emitted group for the lifetime of a `CollapseSolver`. Group members share the occurrence across calls and drains. Use the solver lifetime together with that number if debris from several solvers or a recreated solver can coexist. The content digest from `hash_debris_cmd_into` leaves out the occurrence and can repeat.

If the next pass would exhaust the 64-bit occurrence space, the step sets `occurrence_exhausted` before it clears terrain or appends output for that pass. Resume with a new solver and a new occurrence namespace. Use `cluster_occurrence` for spawn accounting.

## Verification Laws

Run `hirsel test . --all --locked` to verify:

- **V1**: Bitwise determinism (one pinned SHA-256, checked on x86-64 Linux and arm64 macOS).
- **V2**: Mesh rasterization vs brute-force exposed faces + AO; hierarchical DDA vs brute-force L0 walk. The transparent culling law covers every ordered air/opaque/transparent pair inside a chunk and across all seam axes.
- **A1**: Visibility and audio queries never false-occlude on partially solid OR bricks.
- **A2**: Collapse matches brute-force ground BFS (including split bricks and disjoint touching faces) across multi-tick work-budget suspension. Random structures in eight chunks, repeatedly cut and extended, keep exactly the voxels that a voxel-by-voxel support model keeps. Each debris command retains the material of its cleared voxel.
- **F1**: `world_fill_box` leaves L0, materials, every mip level and solid sides equal to a per-voxel `world_set_voxel` loop over random boxes crossing chunk and brick borders.
- **B1**: `world_box_has_solid` equals an OR of `world_is_solid` over every voxel of random, empty and single-voxel boxes, including boxes that cross chunk borders.
- **A3**: 15-bit face-pair air connectivity matches brute-force per-pair flood, and visibility BFS respects sealed walls.
- **V3**: Mesh, carve, DDA, collapse step, air flood, audio probes, and RLE decode admit zero bytes under `bound bytes 0`.
- **V6**: RLE + Raw Flate + XOR-delta wire round-trip reproduces bit-identical chunks.

## License

MIT. See [LICENSE](LICENSE) and [NOTICES.md](NOTICES.md).
