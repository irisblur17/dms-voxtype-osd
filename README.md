# VoxType OSD

A minimal [DankMaterialShell](https://github.com/AvengeMedia/DankMaterialShell) plugin that shows a bottom-screen OSD while [VoxType](https://github.com/peteonrails/voxtype) is recording or transcribing.

## Features

- Live scrolling waveform during recording
- Recording and transcription state indicators
- Cancel button for the active operation
- Native DMS settings for waveform behavior, OSD size, position, and visibility
- Styling that follows the current DMS theme

## Requirements

- DankMaterialShell
- A configured and running VoxType installation
- `/usr/bin/voxtype`
- `/usr/bin/voxtype-audio-bridge`

## Installation

```bash
git clone --depth=1 https://github.com/irisblur17/dms-voxtype-osd.git \
  ~/.config/DankMaterialShell/plugins/VoxTypeOSD
dms restart
```

Open **DMS Settings → Plugins**, scan for plugins if needed, and enable **VoxType OSD**.

## Usage

Use your existing VoxType hotkey or run:

```bash
voxtype record toggle
```

The OSD appears automatically while VoxType is recording or transcribing. Select the close button to cancel the active operation.

This plugin does not register a keyboard shortcut or start the VoxType daemon.

VoxType OSD is an unofficial community integration and is not affiliated with VoxType or DankMaterialShell.
