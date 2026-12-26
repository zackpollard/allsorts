/// A part of what a device has: 80 MB of 2 GB, as on a Samsung TV. Each platform knows what is too little to work with there,
/// and what would only hold what nobody goes back to.
int choosePictureMemory(int memory, {required int least, required int most}) => (memory ~/ 24).clamp(least, most);
