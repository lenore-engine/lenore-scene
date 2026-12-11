# Third-party notices

`src/screen_shadow.zig` ports Bend Studio's dispatch builder to Zig for Lenore.
Copyright 2023 Sony Interactive Entertainment. Licensed under Apache-2.0; see
`LICENSE-APACHE-2.0`. The port uses fixed storage and the camera's Y-up, [0,1]
clip-space convention, with a fixed wave size of 64.

`src/atmosphere.zig` ports the host side of Hillaire's sky and atmosphere
technique (EGSR 2020) from Epic Games' reference implementation,
UnrealEngineSkyAtmosphere. Copyright (c) 2020 Epic Games, Inc. Licensed under
the MIT License, whose full text the file carries.
