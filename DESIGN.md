---
name: mxlt-utils
description: A native Mac utility with warm neutrals and copper only where you act
colors:
  copper: "#DC5924"
  copper-dark: "#F58349"
  copper-text: "#A03E12"
  copper-text-dark: "#FFA574"
  copper-fill: "#B24A1A"
  positive: "#217054"
  positive-dark: "#7BD9AD"
  paper: "#F5F3F0"
  paper-dark: "#201F1E"
  surface: "#FFFEFD"
  surface-dark: "#2D2C2B"
  fine-line: "#E3DFDA"
  fine-line-dark: "#44413F"
  ink: "#1F1D1C"
  ink-dark: "#F3EFEB"
  detail: "#68635F"
  detail-dark: "#BDB8B3"
  on-copper-fill: "#FFFFFF"
typography:
  title:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "22px"
    fontWeight: 600
    lineHeight: "26px"
  feature-title:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "16px"
    fontWeight: 600
  title-small:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "15px"
    fontWeight: 600
    lineHeight: "20px"
  headline:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "13px"
    fontWeight: 700
    lineHeight: "16px"
  body:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "13px"
    fontWeight: 400
    lineHeight: "16px"
  row-title:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "13px"
    fontWeight: 500
    lineHeight: "16px"
  callout:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "12px"
    fontWeight: 400
    lineHeight: "15px"
rounded:
  preview: "12px"
  group: "16px"
spacing:
  row-text: "3px"
  heading-gap: "9px"
  row-y: "12px"
  row-x: "16px"
  section: "20px"
  pane-bottom: "24px"
  pane-x: "28px"
components:
  toolbar-tab:
    textColor: "{colors.detail}"
    typography: "{typography.callout}"
    rounded: "{rounded.group}"
    height: "56px"
    width: "104px"
  toolbar-tab-selected:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.copper-text}"
    rounded: "{rounded.group}"
    height: "56px"
  settings-group:
    backgroundColor: "{colors.surface}"
    rounded: "{rounded.group}"
  settings-group-dark:
    backgroundColor: "{colors.surface-dark}"
    rounded: "{rounded.group}"
  switch-row:
    typography: "{typography.row-title}"
    padding: "12px 16px"
  button-prominent:
    backgroundColor: "{colors.copper-fill}"
    textColor: "{colors.on-copper-fill}"
  button-standard:
    textColor: "{colors.copper-text}"
  button-standard-dark:
    textColor: "{colors.copper-text-dark}"
  status-bar:
    textColor: "{colors.detail}"
    typography: "{typography.callout}"
    padding: "0 24px"
    height: "50px"
  scroll-preview:
    backgroundColor: "{colors.paper}"
    rounded: "{rounded.preview}"
    height: "188px"
---

# Design System: mxlt-utils

Recorded from the code as of version 0.5.4. Colors and shared components are in `Sources/MxltUtils/Settings/SettingsComponents.swift`. The code wins if the two disagree. Sizes are in points on the Mac, written as `px` above because the format requires it.

## Overview

**Creative North Star: "The Copper Fitting"**

mxlt-utils should look like a small, well-made part installed in a Mac. It fits what surrounds it: system type, system controls, a native menu and a normal window. The craft shows in the fit and in one warm material.

That material is copper, and it sits where a hand would go: switches, sliders, the selected pane, a button, a warning that needs an answer. Everything else is warm paper or graphite and stays quiet, so a glance finds what can be changed.

It must never look like a web app in a window. Custom buttons, card grids and controls that don't behave like a Mac's are out.

**Key Characteristics:**

- Native SwiftUI and AppKit controls, tinted rather than redrawn
- Warm neutrals in light and dark, never pure gray backgrounds
- One accent, copper, tuned separately for shapes, text and fills
- Bordered groups of rows with hairline separators
- Flat artwork: fine outlines over one copper shape

## Colors

Warm paper and graphite with a single copper accent. Every color except Copper Fill has a light and a dark value, resolved by macOS as the appearance changes.

### Primary

- **Copper** (`#DC5924` light, `#F58349` dark): the window's tint. Switches, sliders, the blocks and accents in illustrations, and lines in the scroll preview. For shapes only: on light paper it reaches 3.45:1, too low for text.
- **Copper Text** (`#A03E12` light, `#FFA574` dark): copper for words and small symbols. The selected pane, links, button labels, warnings and anything that needs an answer. At least 5.9:1 on both backgrounds.
- **Copper Fill** (`#B24A1A` in both): behind white text on default buttons and the selected segment. White on it reaches 5.4:1.

### Secondary

- **Verdigris** (`positive`, `#217054` light, `#7BD9AD` dark): something is allowed or running. Used for the Allowed label and the ready symbol in the status bar, always with a checkmark.

### Neutral

- **Paper** (`#F5F3F0` light, `#201F1E` dark): the window background and the scroll preview's pad.
- **Surface** (`#FFFEFD` light, `#2D2C2B` dark): groups of settings and the selected pane's fallback background.
- **Fine Line** (`#E3DFDA` light, `#44413F` dark): group borders, row separators and the line above the status bar. Decorative at about 1.2 to 1.6:1, so it never carries meaning alone.
- **Detail** (`#68635F` light, `#BDB8B3` dark): descriptions, values, timestamps and row symbols. At least 5.3:1 on both backgrounds.
- **Ink** (`#1F1D1C` light, `#F3EFEB` dark): outlines and pointers in illustrations, and nothing else.
- Main text uses the system's primary label color, not a custom value.

### Named Rules

**The Three Coppers Rule.** Use Copper for shapes, Copper Text for words and Copper Fill behind white. They are not interchangeable.

**The Where You Touch Rule.** Copper marks something to use, something selected or something that needs an answer. Illustrations are the one exception: each has a Copper block behind its outline. Copper never decorates anything else.

**The Red Means Loss Rule.** In controls, red is only for force quit, which can lose unsaved work. Warnings that lose nothing use Copper Text and a symbol.

**The Contrast Swap Rule.** With Increase Contrast on, Copper Text, Verdigris and Detail become the system label color, and Fine Line becomes the secondary label color. A new text or line color needs the same swap.

## Typography

**Font:** the system font, SF Pro. There is no brand typeface.

Hierarchy comes from weight and color more than size. Most text is 13 or 12 points.

### Hierarchy

- **Title** (semibold, 22): the feature name at the top of a pane.
- **Feature title** (semibold, fixed 16): feature names in General.
- **Small title** (semibold, 15): the scroll preview and the empty Activity pane.
- **Headline** (bold, 13): section headings such as Motion and System, indented 4 from the group's edge.
- **Row title** (medium, 13): the name of a setting.
- **Body** (regular, 13): descriptions beside a title, app names and Activity messages.
- **Callout** (regular or medium, 12): details under a setting, footnotes, the toolbar and the status bar.
- **Caption** (bold or semibold, 10): chevrons and link arrows only, never words.

### Named Rules

**The System Type Rule.** Use SwiftUI text styles for words. Fixed sizes are for symbols, artwork and the 16-point feature titles.

**The Steady Numbers Rule.** Values that change in place, such as speed, distance, counts and times, use monospaced digits.

## Layout

One resizable window: 688 by 628 at first, 640 by 530 at minimum. The title is hidden, and the toolbar shares the title bar area with the window buttons.

- **Structure:** a centered toolbar of four panes, one scrolling column, and a status bar that never scrolls away.
- **Column:** up to 780 wide and centered. Padding is 28 on the sides, 14 above and 24 below.
- **Rhythm:** 20 between sections, 9 between a heading and its group, 12 by 16 inside a typical row, 3 between a row's title and its detail.
- **Rows:** the name on the left, the control on the right. Separators start at the text: inset 16 normally, 50 after an icon and 120 after artwork.
- **Lists that need review** move above the other settings.
- **Popovers** hold extra explanation or the scroll preview, 304 and 340 wide with 18 of padding.

There are no breakpoints. Text wraps, and the column scrolls.

## Elevation & Depth

Depth comes from tone. Surface sits on Paper with a Fine Line border. The shadow under a group only softens its edge.

### Shadow Vocabulary

- **Group** (black at 3.5%, radius 2, down 1): settings groups.
- **Medallion** (black at 6%, radius 3, down 2): the round symbol in the empty Activity pane.

### Named Rules

**The Native Glass Rule.** The selected pane uses macOS 26's own glass effect. With Reduce Transparency, Increase Contrast or an older macOS, it becomes Surface with a Fine Line border. The status bar uses the system bar material. No other pane or group is translucent.

## Shapes

- **Group and selected pane:** rounded by 16, with continuous corners.
- **Scroll preview pad:** rounded by 12.
- **Borders:** 1 point, Fine Line, drawn inside the edge.
- **Icons:** SF Symbols throughout. The selected pane uses the filled version.
- **App icon:** an ivory pointer whose tail forms a close symbol, on an orange gradient. The menu bar uses the same shape as an 18-point template image, so macOS colors it. While everything is paused, it becomes a pause symbol.

### Artwork

Each feature has one small drawing of the thing it works with: windows, a mouse or an installer disk. Each combines fine line and a color block: an Ink outline in front of one solid Copper shape.

- **Line:** one weight, 2.25 on a 96 by 64 drawing, with round ends and corners. The shape inside is filled with Surface.
- **Block:** one Copper shape behind the outline, set off to one side. In Quit on Close it's the second window.
- **Accent:** Copper also fills the part you use: the close button, the wheel or the eject arrow.
- **Pointer:** the dart from the app icon, not the system pointer.

Shapes stand upright and are drawn by hand in `FeatureArtwork.swift`, never assembled from SF Symbols. There are no gradients, highlights, blurs or tilts.

## Components

Native first. macOS supplies the shape and the hover, press, focus and disabled states. mxlt-utils supplies the tint and the arrangement.

### Buttons

- **Prominent:** the native default button in Copper Fill with white text. Used for Allow access and Done.
- **Standard:** the native style with Copper Text. Used for Add app, Clear activity and Pause all features.
- **Borderless:** Copper Text with a symbol, level with a section heading. Used for How it works and Try scrolling.
- **Remove:** a 16-point `minus.circle` in Detail with a 24 by 24 click area.

### Toolbar

Four panes, each a 20-point symbol above a callout label. Tabs are 104 by 56, and Middle scrolling is 124 wide. The selected tab has a filled symbol, Copper Text and a background that slides to it over 0.22 seconds. Hover adds the primary color at 5%. ⌘1 to ⌘4 switch panes.

### Settings groups and rows

A group is Surface with a Fine Line border, holding rows split by separators.

- **Switch row:** a title, an optional detail and symbol, and a native switch.
- **Slider row:** a 120-wide label, a slider and a 50-wide value in monospaced digits.
- **Choice row:** a title beside a 220-wide segmented control in Copper Fill.
- **Feature row:** artwork at 94 by 62, a title with a chevron, a description and a switch. The text opens the pane, and only the switch turns the feature on.

### Exception lists

A heading with a count and an Add app button. Rows show the app's real icon at 24 points and its name. When two apps share a name, the bundle ID appears under each. An empty list says "No exceptions". A damaged one shows a warning and a button to confirm the list.

### Status bar

At least 50 tall and always visible. A symbol and a sentence on the left, Pause or Resume on the right. When something needs attention, the sentence turns Copper Text, gains a chevron and opens the pane that fixes it.

### Scroll preview

Signature component. A dotted pad in a popover where a left-button drag tries the current settings before the feature is on. A dashed copper circle shows the dead zone, and a line follows the pointer.

### Scroll indicator

A 28-point disc at the spot where the wheel was pressed, over any app. Near-black with a white outline, four white arrows and a copper dot, so it reads on any background. It is the same in light and dark, casts no shadow and ignores clicks.

### Menu

A native menu with symbols and checkmarks, and no custom drawing.

### Motion

The sliding toolbar selection and the scroll preview are the only animations. Reduce Motion turns off the slide and the moving dots.

## Do's and Don'ts

### Do:

- **Do** start with the native control and tint it.
- **Do** use Copper Text for words, and Copper only for shapes.
- **Do** say every status in words, with a symbol where there's room. Color alone is never enough.
- **Do** check light, dark, Increase Contrast, Reduce Transparency and Reduce Motion for every change.
- **Do** put new settings in rows inside a bordered group, with the control on the right.
- **Do** draw new illustrations as one Ink outline over one Copper shape.

### Don't:

- **Don't** make it look like a web app in a window, with custom buttons, card grids or controls that don't behave like a Mac's.
- **Don't** put white text on Copper. Use Copper Fill.
- **Don't** use red for anything except losing work.
- **Don't** add a second accent. Verdigris means allowed or running and nothing else.
- **Don't** use gradients, highlights, blurred shadows or SF Symbols in Settings illustrations.
- **Don't** add glass or translucency beyond the selected pane and the status bar.
