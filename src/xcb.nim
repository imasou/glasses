# Thin XCB bindings for glasses.
#
# Types are imported from the real C headers, so struct layouts and field
# offsets are checked by the C compiler instead of hand-computed here.
#
# SPDX-License-Identifier: GPL-3.0-or-later

const
  xh = "<xcb/xcb.h>"
  xauxh = "<xcb/xcb_aux.h>"
  xksh = "<xcb/xcb_keysyms.h>"

type
  Connection* {.importc: "xcb_connection_t", header: xh, incompleteStruct.} = object
  Window* = uint32
  Atom* = uint32
  Keysym* = uint32
  Keycode* = uint8
  Timestamp* = uint32

  Screen* {.importc: "xcb_screen_t", header: xh.} = object
    root*: Window
    root_visual*: uint32
    width_in_pixels*, height_in_pixels*: uint16
    root_depth*: uint8

  GenericEvent* {.importc: "xcb_generic_event_t", header: xh.} = object
    response_type*: uint8
    sequence*: uint16
    full_sequence*: uint32

  GenericError* {.importc: "xcb_generic_error_t", header: xh.} = object
    response_type*, error_code*: uint8
    sequence*: uint16
    resource_id*: uint32
    minor_code*: uint16
    major_code*: uint8

  KeyPressEvent* {.importc: "xcb_key_press_event_t", header: xh.} = object
    detail*: Keycode
    time*: Timestamp
    root*, event*, child*: Window
    root_x*, root_y*, event_x*, event_y*: int16
    state*: uint16

  ButtonPressEvent* {.importc: "xcb_button_press_event_t", header: xh.} = object
    detail*: uint8
    time*: Timestamp
    root*, event*, child*: Window
    root_x*, root_y*, event_x*, event_y*: int16
    state*: uint16

  MotionNotifyEvent* {.importc: "xcb_motion_notify_event_t", header: xh.} = object
    time*: Timestamp
    root_x*, root_y*: int16
    state*: uint16

  ExposeEvent* {.importc: "xcb_expose_event_t", header: xh.} = object
    window*: Window
    count*: uint16

  EnterNotifyEvent* {.importc: "xcb_enter_notify_event_t", header: xh.} = object
    detail*: uint8
    event*: Window
    mode*: uint8

  FocusInEvent* {.importc: "xcb_focus_in_event_t", header: xh.} = object
    detail*: uint8
    event*: Window
    mode*: uint8

  DestroyNotifyEvent* {.importc: "xcb_destroy_notify_event_t", header: xh.} = object
    event*, window*: Window

  UnmapNotifyEvent* {.importc: "xcb_unmap_notify_event_t", header: xh.} = object
    response_type*: uint8
    event*, window*: Window

  MapRequestEvent* {.importc: "xcb_map_request_event_t", header: xh.} = object
    parent*, window*: Window

  ConfigureRequestEvent* {.importc: "xcb_configure_request_event_t", header: xh.} = object
    stack_mode*: uint8
    parent*, window*, sibling*: Window
    x*, y*: int16
    width*, height*, border_width*: uint16
    value_mask*: uint16

  ConfigureNotifyEvent* {.importc: "xcb_configure_notify_event_t", header: xh.} = object
    response_type*: uint8
    event*, window*, above_sibling*: Window
    x*, y*: int16
    width*, height*, border_width*: uint16
    override_redirect*: uint8

  PropertyNotifyEvent* {.importc: "xcb_property_notify_event_t", header: xh.} = object
    window*: Window
    atom*: Atom
    state*: uint8

  ClientMessageData* {.importc: "xcb_client_message_data_t", header: xh, union.} = object
    data32*: array[5, uint32]

  ClientMessageEvent* {.importc: "xcb_client_message_event_t", header: xh.} = object
    response_type*, format*: uint8
    window*: Window
    `type`*: Atom
    data*: ClientMessageData

  MappingNotifyEvent* {.importc: "xcb_mapping_notify_event_t", header: xh.} = object
    request*: uint8

  # Cookies: all are `struct { unsigned int sequence; }`, kept distinct for type safety.
  VoidCookie* {.importc: "xcb_void_cookie_t", header: xh.} = object
    sequence*: cuint
  InternAtomCookie* {.importc: "xcb_intern_atom_cookie_t", header: xh.} = object
  GetPropertyCookie* {.importc: "xcb_get_property_cookie_t", header: xh.} = object
  GetGeometryCookie* {.importc: "xcb_get_geometry_cookie_t", header: xh.} = object
  GetWindowAttributesCookie* {.importc: "xcb_get_window_attributes_cookie_t", header: xh.} = object
  QueryTreeCookie* {.importc: "xcb_query_tree_cookie_t", header: xh.} = object
  GetModifierMappingCookie* {.importc: "xcb_get_modifier_mapping_cookie_t", header: xh.} = object
  GrabPointerCookie* {.importc: "xcb_grab_pointer_cookie_t", header: xh.} = object
  QueryPointerCookie* {.importc: "xcb_query_pointer_cookie_t", header: xh.} = object

  InternAtomReply* {.importc: "xcb_intern_atom_reply_t", header: xh.} = object
    atom*: Atom
  GetPropertyReply* {.importc: "xcb_get_property_reply_t", header: xh.} = object
    format*: uint8
    `type`*: Atom
    value_len*: uint32
  GetGeometryReply* {.importc: "xcb_get_geometry_reply_t", header: xh.} = object
    x*, y*: int16
    width*, height*, border_width*: uint16
  GetWindowAttributesReply* {.importc: "xcb_get_window_attributes_reply_t", header: xh.} = object
    override_redirect*, map_state*: uint8
  QueryTreeReply* {.importc: "xcb_query_tree_reply_t", header: xh.} = object
  GetModifierMappingReply* {.importc: "xcb_get_modifier_mapping_reply_t", header: xh.} = object
    keycodes_per_modifier*: uint8
  GrabPointerReply* {.importc: "xcb_grab_pointer_reply_t", header: xh.} = object
    status*: uint8
  QueryPointerReply* {.importc: "xcb_query_pointer_reply_t", header: xh.} = object
    root_x*, root_y*: int16
    child*: Window

  KeySymbols* {.importc: "xcb_key_symbols_t", header: xksh, incompleteStruct.} = object

const
  XCB_NONE* = 0'u32
  XCB_CURRENT_TIME* = 0'u32
  XCB_NO_SYMBOL* = 0'u32
  XCB_GRAB_ANY* = 0'u8

  # Atoms predefined by the core protocol
  XA_ATOM* = 4'u32
  XA_CARDINAL* = 6'u32
  XA_STRING* = 31'u32
  XA_WINDOW* = 33'u32
  XA_WM_HINTS* = 35'u32
  XA_WM_NAME* = 39'u32
  XA_WM_NORMAL_HINTS* = 40'u32
  XA_WM_SIZE_HINTS* = 41'u32
  XA_WM_CLASS* = 67'u32
  XA_WM_TRANSIENT_FOR* = 68'u32

  # Event codes
  KEY_PRESS* = 2'u8
  BUTTON_PRESS* = 4'u8
  BUTTON_RELEASE* = 5'u8
  MOTION_NOTIFY* = 6'u8
  ENTER_NOTIFY* = 7'u8
  FOCUS_IN* = 9'u8
  DESTROY_NOTIFY* = 17'u8
  UNMAP_NOTIFY* = 18'u8
  MAP_REQUEST* = 20'u8
  CONFIGURE_NOTIFY* = 22'u8
  CONFIGURE_REQUEST* = 23'u8
  PROPERTY_NOTIFY* = 28'u8
  CLIENT_MESSAGE* = 33'u8
  MAPPING_NOTIFY* = 34'u8

  # Event masks
  EVENT_MASK_KEY_PRESS* = 1'u32 shl 0
  EVENT_MASK_BUTTON_PRESS* = 1'u32 shl 2
  EVENT_MASK_BUTTON_RELEASE* = 1'u32 shl 3
  EVENT_MASK_ENTER_WINDOW* = 1'u32 shl 4
  EVENT_MASK_POINTER_MOTION* = 1'u32 shl 6
  EVENT_MASK_STRUCTURE_NOTIFY* = 1'u32 shl 17
  EVENT_MASK_SUBSTRUCTURE_NOTIFY* = 1'u32 shl 19
  EVENT_MASK_SUBSTRUCTURE_REDIRECT* = 1'u32 shl 20
  EVENT_MASK_FOCUS_CHANGE* = 1'u32 shl 21
  EVENT_MASK_PROPERTY_CHANGE* = 1'u32 shl 22

  # Window attributes (xcb_cw_t)
  CW_BORDER_PIXEL* = 1'u32 shl 3
  CW_OVERRIDE_REDIRECT* = 1'u32 shl 9
  CW_BACK_PIXEL* = 1'u32 shl 1
  EVENT_MASK_EXPOSURE* = 1'u32 shl 15
  EXPOSE* = 12'u8
  WINDOW_CLASS_INPUT_OUTPUT* = 1'u16
  CW_EVENT_MASK* = 1'u32 shl 11

  # ConfigureWindow value mask (xcb_config_window_t)
  CONFIG_X* = 1'u16
  CONFIG_Y* = 2'u16
  CONFIG_WIDTH* = 4'u16
  CONFIG_HEIGHT* = 8'u16
  CONFIG_BORDER_WIDTH* = 16'u16
  CONFIG_SIBLING* = 32'u16
  CONFIG_STACK_MODE* = 64'u16
  STACK_MODE_ABOVE* = 0'u32
  STACK_MODE_BELOW* = 1'u32

  # Modifier masks
  MOD_SHIFT* = 1'u16
  MOD_LOCK* = 2'u16
  MOD_CONTROL* = 4'u16
  MOD_1* = 8'u16
  MOD_2* = 16'u16
  MOD_3* = 32'u16
  MOD_4* = 64'u16
  MOD_5* = 128'u16
  MOD_ANY* = 0x8000'u16

  PROP_MODE_REPLACE* = 0'u8
  PROP_MODE_APPEND* = 2'u8
  GRAB_MODE_SYNC* = 0'u8
  GRAB_MODE_ASYNC* = 1'u8
  GRAB_STATUS_SUCCESS* = 0'u8
  ALLOW_REPLAY_POINTER* = 2'u8
  INPUT_FOCUS_POINTER_ROOT* = 1'u8
  MAP_STATE_VIEWABLE* = 2'u8
  WINDOW_CLASS_INPUT_ONLY* = 2'u16
  MAPPING_KEYBOARD* = 1'u8
  NOTIFY_MODE_NORMAL* = 0'u8
  NOTIFY_DETAIL_INFERIOR* = 2'u8

{.push importc, header: xh.}
proc xcb_connect*(display: cstring, screen: ptr cint): ptr Connection
proc xcb_disconnect*(c: ptr Connection)
proc xcb_connection_has_error*(c: ptr Connection): cint
proc xcb_get_file_descriptor*(c: ptr Connection): cint
proc xcb_flush*(c: ptr Connection): cint
proc xcb_generate_id*(c: ptr Connection): uint32
proc xcb_poll_for_event*(c: ptr Connection): ptr GenericEvent
proc xcb_poll_for_queued_event*(c: ptr Connection): ptr GenericEvent
proc xcb_request_check*(c: ptr Connection, cookie: VoidCookie): ptr GenericError
proc xcb_no_operation*(c: ptr Connection): VoidCookie

proc xcb_intern_atom*(c: ptr Connection, only_if_exists: uint8, name_len: uint16, name: cstring): InternAtomCookie
proc xcb_intern_atom_reply*(c: ptr Connection, cookie: InternAtomCookie, e: ptr ptr GenericError): ptr InternAtomReply

proc xcb_change_window_attributes*(c: ptr Connection, w: Window, mask: uint32, values: pointer): VoidCookie
proc xcb_change_window_attributes_checked*(c: ptr Connection, w: Window, mask: uint32, values: pointer): VoidCookie
proc xcb_configure_window*(c: ptr Connection, w: Window, mask: uint16, values: pointer): VoidCookie
proc xcb_map_window*(c: ptr Connection, w: Window): VoidCookie
proc xcb_create_window*(c: ptr Connection, depth: uint8, wid, parent: Window, x, y: int16,
                        width, height, border: uint16, class: uint16, visual: uint32,
                        mask: uint32, values: pointer): VoidCookie
proc xcb_destroy_window*(c: ptr Connection, w: Window): VoidCookie
proc xcb_create_pixmap*(c: ptr Connection, depth: uint8, pid: uint32, drawable: uint32, width, height: uint16): VoidCookie
proc xcb_free_pixmap*(c: ptr Connection, pid: uint32): VoidCookie
proc xcb_create_gc*(c: ptr Connection, gc: uint32, drawable: uint32, mask: uint32, values: pointer): VoidCookie
proc xcb_free_gc*(c: ptr Connection, gc: uint32): VoidCookie
proc xcb_copy_area*(c: ptr Connection, src, dst: uint32, gc: uint32, sx, sy, dx, dy: int16, w, h: uint16): VoidCookie
proc xcb_kill_client*(c: ptr Connection, resource: uint32): VoidCookie
proc xcb_set_input_focus*(c: ptr Connection, revert_to: uint8, focus: Window, time: Timestamp): VoidCookie
proc xcb_send_event*(c: ptr Connection, propagate: uint8, dest: Window, mask: uint32, event: pointer): VoidCookie

proc xcb_change_property*(c: ptr Connection, mode: uint8, w: Window, prop, typ: Atom,
                          format: uint8, n: uint32, data: pointer): VoidCookie
proc xcb_delete_property*(c: ptr Connection, w: Window, prop: Atom): VoidCookie
proc xcb_get_property*(c: ptr Connection, delete: uint8, w: Window, prop, typ: Atom,
                       offset, length: uint32): GetPropertyCookie
proc xcb_get_property_reply*(c: ptr Connection, cookie: GetPropertyCookie, e: ptr ptr GenericError): ptr GetPropertyReply
proc xcb_get_property_value*(r: ptr GetPropertyReply): pointer
proc xcb_get_property_value_length*(r: ptr GetPropertyReply): cint

proc xcb_get_geometry*(c: ptr Connection, w: Window): GetGeometryCookie
proc xcb_get_geometry_reply*(c: ptr Connection, cookie: GetGeometryCookie, e: ptr ptr GenericError): ptr GetGeometryReply
proc xcb_get_window_attributes*(c: ptr Connection, w: Window): GetWindowAttributesCookie
proc xcb_get_window_attributes_reply*(c: ptr Connection, cookie: GetWindowAttributesCookie,
                                      e: ptr ptr GenericError): ptr GetWindowAttributesReply
proc xcb_query_tree*(c: ptr Connection, w: Window): QueryTreeCookie
proc xcb_query_tree_reply*(c: ptr Connection, cookie: QueryTreeCookie, e: ptr ptr GenericError): ptr QueryTreeReply
proc xcb_query_tree_children*(r: ptr QueryTreeReply): ptr UncheckedArray[Window]
proc xcb_query_tree_children_length*(r: ptr QueryTreeReply): cint
proc xcb_query_pointer*(c: ptr Connection, w: Window): QueryPointerCookie
proc xcb_query_pointer_reply*(c: ptr Connection, cookie: QueryPointerCookie, e: ptr ptr GenericError): ptr QueryPointerReply

proc xcb_grab_key*(c: ptr Connection, owner_events: uint8, grab_window: Window, modifiers: uint16,
                   key: Keycode, pointer_mode, keyboard_mode: uint8): VoidCookie
proc xcb_ungrab_key*(c: ptr Connection, key: Keycode, grab_window: Window, modifiers: uint16): VoidCookie
proc xcb_grab_button*(c: ptr Connection, owner_events: uint8, grab_window: Window, event_mask: uint16,
                      pointer_mode, keyboard_mode: uint8, confine_to: Window, cursor: uint32,
                      button: uint8, modifiers: uint16): VoidCookie
proc xcb_ungrab_button*(c: ptr Connection, button: uint8, grab_window: Window, modifiers: uint16): VoidCookie
proc xcb_grab_pointer*(c: ptr Connection, owner_events: uint8, grab_window: Window, event_mask: uint16,
                       pointer_mode, keyboard_mode: uint8, confine_to: Window, cursor: uint32,
                       time: Timestamp): GrabPointerCookie
proc xcb_grab_pointer_reply*(c: ptr Connection, cookie: GrabPointerCookie, e: ptr ptr GenericError): ptr GrabPointerReply
proc xcb_ungrab_pointer*(c: ptr Connection, time: Timestamp): VoidCookie
proc xcb_allow_events*(c: ptr Connection, mode: uint8, time: Timestamp): VoidCookie

proc xcb_get_modifier_mapping*(c: ptr Connection): GetModifierMappingCookie
proc xcb_get_modifier_mapping_reply*(c: ptr Connection, cookie: GetModifierMappingCookie,
                                     e: ptr ptr GenericError): ptr GetModifierMappingReply
proc xcb_get_modifier_mapping_keycodes*(r: ptr GetModifierMappingReply): ptr UncheckedArray[Keycode]
{.pop.}

proc xcb_aux_get_screen*(c: ptr Connection, screen: cint): ptr Screen {.importc, header: xauxh.}
type VisualType* {.importc: "xcb_visualtype_t", header: xh, incompleteStruct.} = object
proc xcb_aux_find_visual_by_id*(s: ptr Screen, id: uint32): ptr VisualType {.importc, header: xauxh.}

# Extensions & RandR 1.5 monitors.
const rrh = "<xcb/randr.h>"
type
  Extension* {.importc: "xcb_extension_t", header: xh, incompleteStruct.} = object
  QueryExtensionReply* {.importc: "xcb_query_extension_reply_t", header: xh.} = object
    present*, major_opcode*, first_event*: uint8
  RandrMonitorInfo* {.importc: "xcb_randr_monitor_info_t", header: rrh.} = object
    primary*: uint8
    x*, y*: int16
    width*, height*: uint16
  RandrMonitorInfoIterator* {.importc: "xcb_randr_monitor_info_iterator_t", header: rrh.} = object
    data*: ptr RandrMonitorInfo
    rem*: cint
  RandrGetMonitorsReply* {.importc: "xcb_randr_get_monitors_reply_t", header: rrh, incompleteStruct.} = object
  RandrGetMonitorsCookie* {.importc: "xcb_randr_get_monitors_cookie_t", header: rrh.} = object
  RandrQueryVersionReply* {.importc: "xcb_randr_query_version_reply_t", header: rrh.} = object
    major_version*, minor_version*: uint32
  RandrQueryVersionCookie* {.importc: "xcb_randr_query_version_cookie_t", header: rrh.} = object
var xcb_randr_id* {.importc, header: rrh.}: Extension
const
  RANDR_SCREEN_CHANGE_NOTIFY* = 0'u8
  RANDR_NOTIFY* = 1'u8
  RANDR_NOTIFY_MASK_SCREEN_CHANGE* = 1'u16
  RANDR_NOTIFY_MASK_CRTC_CHANGE* = 2'u16
  RANDR_NOTIFY_MASK_OUTPUT_CHANGE* = 4'u16
proc xcb_get_extension_data*(c: ptr Connection, ext: ptr Extension): ptr QueryExtensionReply {.importc, header: xh.}
{.push importc, header: rrh.}
proc xcb_randr_query_version*(c: ptr Connection, major, minor: uint32): RandrQueryVersionCookie
proc xcb_randr_query_version_reply*(c: ptr Connection, ck: RandrQueryVersionCookie, e: pointer): ptr RandrQueryVersionReply
proc xcb_randr_select_input*(c: ptr Connection, w: Window, mask: uint16): VoidCookie
proc xcb_randr_get_monitors*(c: ptr Connection, w: Window, active: uint8): RandrGetMonitorsCookie
proc xcb_randr_get_monitors_reply*(c: ptr Connection, ck: RandrGetMonitorsCookie, e: pointer): ptr RandrGetMonitorsReply
proc xcb_randr_get_monitors_monitors_iterator*(r: ptr RandrGetMonitorsReply): RandrMonitorInfoIterator
proc xcb_randr_monitor_info_next*(it: ptr RandrMonitorInfoIterator)
{.pop.}

# xcb-cursor: loads themed cursors (XCURSOR_THEME/XCURSOR_SIZE, Xcursor.* resources).
type CursorContext* {.importc: "xcb_cursor_context_t", header: "<xcb/xcb_cursor.h>", incompleteStruct.} = object
const CW_CURSOR* = 1'u32 shl 14
{.push importc, header: "<xcb/xcb_cursor.h>".}
proc xcb_cursor_context_new*(c: ptr Connection, screen: ptr Screen, ctx: ptr ptr CursorContext): cint
proc xcb_cursor_load_cursor*(ctx: ptr CursorContext, name: cstring): uint32
proc xcb_cursor_context_free*(ctx: ptr CursorContext)
{.pop.}

{.push importc, header: xksh.}
proc xcb_key_symbols_alloc*(c: ptr Connection): ptr KeySymbols
proc xcb_key_symbols_free*(syms: ptr KeySymbols)
proc xcb_key_symbols_get_keysym*(syms: ptr KeySymbols, code: Keycode, col: cint): Keysym
proc xcb_key_symbols_get_keycode*(syms: ptr KeySymbols, sym: Keysym): ptr UncheckedArray[Keycode]
proc xcb_refresh_keyboard_mapping*(syms: ptr KeySymbols, ev: ptr MappingNotifyEvent): cint
{.pop.}

proc xkb_keysym_from_name*(name: cstring, flags: cint): Keysym {.importc, header: "<xkbcommon/xkbcommon.h>".}

proc c_free*(p: pointer) {.importc: "free", header: "<stdlib.h>".}

template withReply*[T](reply: ptr T, body: untyped) =
  ## Run `body` with `it` bound to a non-nil reply, then free it.
  let it {.inject.} = reply
  if it != nil:
    try: body
    finally: c_free(it)
