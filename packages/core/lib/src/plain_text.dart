/// What is left of Markdown or HTML when it can only be read, not pressed.
String plainText(String formatted) => formatted
    .replaceAll(RegExp('<br ?/?>|</p>'), '\n')
    .replaceAll(RegExp('<[^>]*>'), '')
    .replaceAllMapped(RegExp(r'!?\[([^\]]*)\]\(([^)]*)\)'), (link) => link[1]!)
    .replaceAll(RegExp(r'^\s{0,3}(#{1,6}|>)\s+', multiLine: true), '')
    .replaceAllMapped(RegExp(r'(?<!\w)(\*\*|__|[*_`])(?=\S)(.+?)(?<=\S)\1(?!\w)'), (marked) => marked[2]!)
    .trim();
