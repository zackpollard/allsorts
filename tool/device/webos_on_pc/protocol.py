"""protocol.py <from> <to>: copies a protocol of webOS OSE and adds what TVs have beyond it. What that is called and what it
says is not published. So here it says one number, which keeps the app from taking a number for the place of a text."""
import re
import sys

KEYBOARD_BEYOND = "set_max_text_length|set_platform_data|set_enter_key_type|set_input_panel_rect|reset_input_panel_rect"
LATER = "".join(f'<request name="later_{number}" SINCE><arg name="value" type="uint"/></request>' for number in range(1, 13))


def extend(text, name, since):
    """The interface with room for more at its end, because the place of a request is its number."""
    later = LATER.replace("SINCE", f'since="{since}"')
    return re.sub(rf'(<interface name="{name}".*?)(</interface>)', rf"\1{later}\2", text, flags=re.S)


source, target = sys.argv[1:]
with open(source) as file:
    text = file.read()
if source.endswith("/text.xml"):
    text = re.sub(rf'<request name="({KEYBOARD_BEYOND})".*?</request>', "", text, flags=re.S)
    text = extend(text, "text_model", since=1)
if source.endswith("/webos-shell.xml"):
    # The engine for webOS 27 ends when a TV has only the second version.
    text = re.sub(r'(<interface name="wl_webos_shell(?:_surface)?" version=)"2"', r'\1"3"', text)
    text = extend(text, "wl_webos_shell_surface", since=3)
with open(target, "w") as file:
    file.write(text)
