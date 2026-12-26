// The TV's own translations. Every text stays as it is.
#include <string>

class ResBundle {
 public:
  ResBundle(std::string, std::string, std::string);
  std::string getLocString(const std::string&);
};

ResBundle::ResBundle(std::string, std::string, std::string) {}
std::string ResBundle::getLocString(const std::string& text) { return text; }
