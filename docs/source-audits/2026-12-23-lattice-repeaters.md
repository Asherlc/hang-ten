# Lattice 7/3 repeaters source audit

Checked 2026-12-23. The primary source is the [Triple Rung Wooden Hangboard instructions, page 2](https://latticetraining.com/app/uploads/2020/07/Triple-Run-Instructions-130x500mm-Folded-Print-Ready-PDF.pdf#page=2), linked by the [manufacturer product page](https://latticetraining.com/product/triple-rung-wooden-hangboard/). Page 2’s How To Train and three 7:3 panels support the imported prescriptions.

| Plan | Sets × reps | Tested maximum load | Recovery between sets | Total |
| --- | ---: | ---: | ---: | ---: |
| Aerobic Capacity | 5 × 18 | 30% | 4 min | 1,860 s |
| Aerobic Power | 6 × 12 | 50% | 4 min | 1,920 s |
| Anaerobic Capacity | 6 × 5 | 70% | 3 min | 1,200 s |

Each repetition is a 7-second hang followed by 3 seconds of rest, including the final repetition in each set. Recovery blocks occur only between sets. Totals equal sets times repetitions times 10 seconds, plus sets minus one times recovery seconds. The manual defines maximum load score as bodyweight plus added load. Its 20 mm two-arm test is solely for testing and gives no training depth.

The guide depicts two arms hanging from an edge and gives no workout-specific edge depth, grip, or finger selection. Plans use two simultaneous unqualified edge predicates, with no board ID, grip, finger configuration, or depth. Athlete selection of a measured training edge is a runtime setup choice. Only these three Lattice plan IDs opt into the existing depth-choice flow when measured edges are available.

Metadata uses the manufacturer category, descriptive Endurance level, editorial `fingerEndurance` focus for forearm capacity, power endurance, and fatigue resistance, plus the `repeaters` workout label. Plan IDs are `lattice.7-3.aerobic-capacity`, `lattice.7-3.aerobic-power`, and `lattice.7-3.anaerobic-capacity`. All share group `lattice.7-3` / “Lattice · 7/3 Repeaters”. Subtitle percentages match the panels. No warm-up, cooldown, or 85% Max Strength protocol is imported.

## Board mapping

Checked 2026-12-23 against the [Lattice product page](https://latticetraining.com/product/triple-rung-wooden-hangboard/). Lattice describes the Triple Rung as Extra Wide at 55 cm and says its three edges span the board for hands of any width. The `handCapacity` field is set to `2` on `edge-45`, `edge-20`, and `edge-10` in `Hangboards/lattice-triple-rung.FCStd`. These three contacts are the full-width edges, and the published width supports both hands on each edge. No other contact fields or geometry changed. The training plans remain board-agnostic and retain unqualified edge targets.

## Shared block mapping

`lattice.7-3.rep` contains `lattice.7-3.hang` at 7 seconds and `lattice.7-3.rest` at 3 seconds. Each set reference repeats that pair 18, 12, or 5 times, including the final 3-second rest. `lattice.7-3.recovery-240` is used only between sets for the aerobic plans and states “Rest for 4 minutes between sets.” `lattice.7-3.recovery-180` is used only between anaerobic capacity sets and states “Rest for 3 minutes between sets.”

The optional target-load input calculates the target from the athlete’s tested maximum for the selected hold and grip, including bodyweight. It is separate from session weight tracking and never records the calculated target as actual load. Boards without a matching edge use the existing explicit hold-substitution flow, which requires the athlete to choose a compatible hold. The Lattice [training plans guidance, page 10](https://latticetraining.com/app/uploads/2021/12/Lattice-Training-Plans-Lockdown-Guidance.pptx.pdf#page=10), checked 2026-12-23, advises adjusting load for grip. This supports adjusting load for the selected grip and gives no evidence that pockets are equivalent to edges.
