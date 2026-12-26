#pragma once

/// A TV keeps to itself what a program says, and LG's release builds write nothing down. So a development build writes into
/// the file that LG's debug builds use, appdata/log/<id>, also when it ends before the app itself can report anything. The
/// file of the last start is kept beside it. The real app does none of this.
void StartDevelopmentLog();
