# 0023: Styling with daisyUI

Date: 2026-12-21, amended the same day (D2). Status: proposed.
How the pages look, which 0022 left open.

## Context

Dustin wants the app to look nice and modern, and is used to component libraries in React.
0022 rules out Blazor's interactive modes, and with them most Blazor component libraries
(MudBlazor, Fluent UI Blazor, Radzen), which need them. So the look comes from a CSS library,
and the components come from our own Razor components wrapping it.

Options weighed: daisyUI on Tailwind CSS (components as CSS classes such as `btn`, `card`,
`modal`, `alert`, with themes), Bootstrap 5 (complete, no build step, looks generic, some
components need its JavaScript), Pico CSS (styles plain HTML, too few components for staff
screens), Web Awesome, formerly Shoelace (web components, which need JavaScript to render
and so conflict with 0022 D4). Drivers mostly use phones, so it must work well on small
screens; all four do.

## Decision

- **D1: daisyUI 5 on Tailwind CSS,** pure CSS, so pages still work without JavaScript
  (0022 D4).
- **D2: The CSS is built with Tailwind's standalone CLI,** a single program, with daisyUI's
  bundle files beside it: no Node.js and no npm in the repository. The CLI and daisyUI
  versions are pinned and their downloads checked against a checksum. The CLI is a native
  program, so the build downloads the one for the machine it runs on: linux-x64 (Dustin's
  laptop, CI's test job) or linux-arm64 (CI's image runner, and the Docker build stage
  there), each with its own pinned checksum. The build runs as part
  of the .NET build, so `dotnet build`, the tests and the Docker image all get the same CSS;
  the generated file is not committed.
- **D3: Themes: daisyUI's built-in `light` (the default) and `dark`,** picked by the
  device's own dark-mode setting (`themes: light --default, dark --prefersdark;`). Only
  these two are built in. Changing or adding themes later, or a custom theme in a food
  drive's colours, is a change to that one line or a theme block, not to the pages.
- **D4: Pages use our own Razor components,** in one shared folder of the Web project
  (`Button`, `TextField`, `Card`, `Alert` and so on), and only those components use
  daisyUI's component classes. Pages may use Tailwind's utility classes for layout and
  spacing. Moving to another CSS library later means rewriting the shared components, not
  the pages.
- **D5: Emails don't use daisyUI or Tailwind;** email clients support too little CSS. The
  email layout (0022 D5) uses tables and inline styles, with colours copied from the light
  theme.

## Consequences

- Each change to a page's markup may need the CSS rebuilt; while developing, the CLI's
  watch mode does it. Tailwind finds the classes it needs by scanning the `.razor` files,
  so a class name built from pieces at run time (`"btn-" + kind`) is missed and must be
  written out whole.
- The first build on a machine downloads the CLI (once, then cached); CI and the Docker
  build download it too, from GitHub's release assets.
- Built-in themes can be seen at daisyui.com/docs/themes; daisyUI's theme generator makes a
  custom one.
