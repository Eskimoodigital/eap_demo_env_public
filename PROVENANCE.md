# Provenance

This kit was assembled by the kit's own assembly tooling from the EVA Networks
demonstration repository `eva-demo-env-build`. It is generated: every file in
it has a source in that repository, and the way to change one is to change the
source and cut again.

| What | Value |
| --- | --- |
| Source repository | `eva-demo-env-build` |
| Commit | `02c868584391542b689b8e253b552a2324238a8f` |
| Console source | `workloads/agent-ui`, last changed in `5e7feeaadc160f8e695a4b10bf0cf54e0ca5957d` |

`app/` is that console, copied through the assembly tooling's own declared
transforms, which omit the parts that are not shipped - the test suites, the
design prototypes, the second agent adapter and the themes that are not Signal
Box - and rewrite the comments that referred to them: a comment that named an
internal estate, a file this cut drops, a path inside a repository of ours or a
document of ours. A comment is rewritten rather than deleted wherever it still
says something true of this tree; where it described machinery this cut does
not contain, it is gone. `app/static/fonts/OFL.txt` is the one file under
`app/` that is the kit's own rather than the console's: it carries the licence
and the copyright notices the font files beside it travel under. Nothing else
under `app/` differs from the source commit above.

No timestamp is recorded here on purpose: two cuts of the same commit are
byte-identical, so a diff of two kits shows what actually changed.
