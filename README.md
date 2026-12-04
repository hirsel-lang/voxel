# hirsel.ai/voxel

Deterministic, zero-allocation destructible `32³` voxel engine in pure Hirsel.

## Modules

- `storage.hirsel`: `32³` chunks with homogeneous elision, `L0` occupancy bitset (`1024 × u32`), `L1/L2` OR pyramid, A1 `L1/L2` AND pyramid, materials, lazy 2-bit damage, deterministic `World`, and the bulk `world_box_has_solid` box query (one chunk lookup per touched chunk, empty bricks skipped through the OR pyramid).
- `carve.hirsel`: 12-byte `VoxelCarveCmd` records and per-voxel `DebrisSpawnCmd` records with an exact `u8` material ID; pure-integer sphere, box, brick-clear, masked brick-clear, and voxel-set edits, plus `world_fill_box`, the bulk filling counterpart of `carve_box` (mips and solid sides recomputed once per touched chunk).
- `mesh.hirsel`: Zero-allocation `Simd[u64, 4]` binary greedy mesher with baked 4×2-bit AO, emitting packed `Quad8` (8 B) and `Quad4` (4 B) into `Bytes`.
- `queue.hirsel`: Per-chunk monotonic revision tracking, urgent/normal dual remesh queues, in-flight deduplication with redirty, and selective boundary neighbor propagation.
- `dda.hirsel`: Hierarchical Amanatides–Woo DDA with octant mirroring, bit-count skips, exact 128-bit rational tie-breaking, OR-pyramid skipping, and A1 AND-pyramid early-out.
- `air.hirsel`: A3 15-bit face-pair air connectivity via Kogge–Stone Z-column word-parallel flood, plus Tom Crawley's chunk visibility traversal BFS.
- `collapse.hirsel`: A2 bounded-depth Even–Shiloach brick support tree on `(brick, component)` pairs with 16-bit face-pattern intersection, a solver-counted work budget per `collapse_step` that suspends and resumes exactly, plain owned (`send`) solver state, and exact carve command emission (a whole-brick clear only when the brick empties, masked brick clears otherwise). Collapse emits one debris command per cleared voxel.
- `audio.hirsel`: A8 reverb probes (12–16 rays: mean hit distance and sky-escape fraction) and per-source material-weighted occlusion thickness reading only `L0` or the `AND` pyramid.
- `wire.hirsel`: 12-byte header + XOR-delta RLE + Raw Flate (level 1) chunk replication with fused zero-allocation RLE decode.
- `voxel.hirsel`: Top-level package helpers and deterministic SHA-256 state hashing.

## Servicing structural collapse

`collapse_step` can suspend while maintaining support or while finalizing detached components. Both phases report `suspended = true`. During support maintenance, carve notifications are legal. During finalization, finish the active pass before changing terrain occupancy or materials or calling `collapse_notify_brick_carved` or `collapse_notify_box_carved`. Finalization can suspend before it produces output, so an empty call also leaves the phase ambiguous.

When driving the solver through `CollapseTickResult`, defer terrain edits and notifications on any suspension until a call reports `converged = true`. Keep the same world and cluster limit while resuming, and drain each call's carve and debris outputs in order. If `output_full` is true, the next component is untouched. Resume with enough space for its whole output.

`DebrisSpawnCmd.cluster_id` is a deterministic 32-bit hash of a group of ordered detached components. All debris commands in that group share the hash, including across calls. Distinct groups can share the same hash within one pass. Use the hash as a repeatable label. Use ordered occurrences for identity, deduplication, or spawn accounting. A change in the hash alone cannot recover exact group boundaries. `CollapseTickResult.debris_clusters` counts group occurrences on the call that emits their first debris command, so sum it across calls for a pass total.

## Verification Laws

Run `hirsel test . --locked` to verify:

- **V1**: Cross-ISA bitwise determinism (pinned SHA-256 across Cranelift, LLVM, x86_64 Linux, and aarch64 Darwin).
- **V2**: Mesh rasterization vs brute-force exposed faces + AO; hierarchical DDA vs brute-force L0 walk.
- **A1**: Visibility and audio queries never false-occlude on partially solid OR bricks.
- **A2**: Collapse matches brute-force ground BFS (including split bricks and disjoint touching faces) across multi-tick work-budget suspension. Each debris command retains the material of its cleared voxel.
- **F1**: `world_fill_box` leaves L0, materials, every mip level and solid sides equal to a per-voxel `world_set_voxel` loop over random boxes crossing chunk and brick borders.
- **B1**: `world_box_has_solid` equals an OR of `world_is_solid` over every voxel of random, empty and single-voxel boxes, including boxes that cross chunk borders.
- **A3**: 15-bit face-pair air connectivity matches brute-force per-pair flood, and visibility BFS respects sealed walls.
- **V3**: Mesh, carve, DDA, collapse step, air flood, audio probes, and RLE decode admit zero bytes under `bound bytes 0`.
- **V6**: RLE + Raw Flate + XOR-delta wire round-trip reproduces bit-identical chunks.

## License

MIT. See [LICENSE](LICENSE) and [NOTICES.md](NOTICES.md).
