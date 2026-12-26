"""protocol.py <from> <to>: copies a protocol of webOS OSE. The TV's own version of the keyboard's one goes on in another way after
hide_input_panel, and has more. Here all of that has one number, so that nothing takes a number for the address of a text."""
import re, sys
text = open(sys.argv[1]).read()
if sys.argv[1].endswith("/text.xml"):
    start = text.index('<interface name="text_model"')
    end = text.index("</interface>", start)
    head, model = text[:start], text[start:end]
    model = re.sub(r'<request name="(set_max_text_length|set_platform_data|set_enter_key_type|set_input_panel_rect|reset_input_panel_rect)".*?</request>', "", model, flags=re.S)
    model += "".join(f'<request name="later_{n}"><arg name="value" type="uint"/></request>' for n in range(1, 13))
    text = head + model + text[end:]
open(sys.argv[2], "w").write(text)
