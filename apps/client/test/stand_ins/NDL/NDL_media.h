#pragma once

// The functions of an LG TV's media library that `films.cc` asks for, as LG's open plugins call them
// (https://github.com/lg-flutter-webos/plugins). For the stand-in beside this: the app for a TV is built with LG's own.
extern "C" {
int NDL_MediaSetPlayer(int place);
int NDL_MediaInit(int);
int NDL_MediaInitWithWindowId(int, const char* window);
int NDL_MediaSubscribeEvents(void (*hear)(char* event));
int NDL_MediaLoadWithOption(const char* address, const char* options);
int NDL_MediaUnload();
int NDL_MediaPlay();
int NDL_MediaPause();
int NDL_MediaSeekTo(long long milliseconds);
int NDL_MediaSetPlaybackRate(double speed);
int NDL_MediaSelectTrack(const char* kind, int number);
long long NDL_MediaGetCurrentPosition();
const char* NDL_MediaGetError();
}
