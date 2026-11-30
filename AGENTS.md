# UI foundation

All new or changed application-owned UI uses `OmnivoxNeo/UI/` (Neo UI).
Read `docs/neo-ui-framework.md` before extending navigation, controls, menus,
presentations, keyboard commands, pointer behavior, or focus management.

- No Liquid Glass, Material fills, lifted hover effects, private API appearance
  manipulation, or design-compatibility opt-outs in app-owned chrome.
- Use Neo navigation/presentation/menu/control APIs; retain public native text,
  drawing, scrolling and system-owned permission/file/share behavior.
- Scope commands to the active scene/feature; preserve native editing responders.
- Measure available window dimensions. Preserve touch/Pencil, accessibility,
  per-profile storage and existing feature behavior.
- Run `python3 Tests/check-neo-ui-architecture.py`, relevant policy/regression
  checks, and the appropriate platform build after framework changes.
- Describe actual simulator/hardware verification accurately. Do not claim
  physical iPad/input-device testing from static checks or simulator captures.
