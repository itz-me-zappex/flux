# To check option repeating and exit with an error if that happens
option_repeat_check(){
  if [[ -n "${!1}" ]]; then
    message --error-opt "Option '$2' is repeated!"
    exit 1
  fi
}

# To obtain values from command line options
cmdline_get(){
  local local_write_shift_to="$1" local_check="$2" local_option="$3" \
        local_short_option="$4" local_target="$5"

  shift 5 # everything else handled as options

  # Remember that option is passed to check whether it is passed
  # again or not
  option_repeat_check "$local_check" "$local_option"
  printf -v "$local_check" '%u' '1'

  # Define option type and remember specified value
  # 'short', 'long' or 'long=value'
  case "$1" in
  "$local_option" | "$local_short_option" )
    # Remember value only if that is not an another option
    # Regexp means long or short option
    if [[ -n "$2" &&
          ! "$2" =~ ^(--.*|-.*)$ ]]; then
      printf -v "$local_target" '%s' "$2"
      printf -v "$local_write_shift_to" '%u' '2'
    else
      printf -v "$local_write_shift_to" '%u' '1'
    fi
  ;;
  * )
    # Remove option name from string
    printf -v "$local_target" '%s' "${1/"$local_option"=/}"
    printf -v "$local_write_shift_to" '%u' '1'
  esac
}

# To check process existence
check_pid_existence(){
  local local_pid="$1"

  if [[ -d "/proc/$local_pid" ]]; then
    return 0
  else
    return 1
  fi
}

# Used in 'exec_focus()' and 'exec_unfocus()' as wrapper
# to run commands
exec_on_event(){
  local local_section="$1" local_end_of_msg="$2" local_command_type="$3" \
        local_event_type="$4" local_event_command="$5"

  # Workaround for case when new line character is passed as command
  # Caused by appending support (using '+=' key declaration)
  if [[ -z "$local_event_command" ]]; then
    return 0
  fi

  # Figure out with whether spawn shell or not
  local local_get_realpath_result
  get_realpath "$local_event_command"
  if [[ -f "$local_get_realpath_result" &&
        -x "$local_get_realpath_result" ]]; then
    # Do not spawn shell if command is path to executable
    local local_event_command="$local_get_realpath_result"
  else
    # Do not spawn shell if command is executable in '$PATH'
    if [[ "$(LC_ALL=C type -a "$local_event_command" 2>/dev/null)" != *' is /'* ]]; then
      local local_spawn_shell='1'
      local local_command_executed_via='via shell '
    fi
  fi

  # Run command separately from daemon in background
  if [[ -z "$local_spawn_shell" ]]; then
    nohup setsid "$local_event_command" > /dev/null 2>&1 &
  else
    nohup setsid bash -c "$local_event_command" > /dev/null 2>&1 &
  fi
  disown "$!" > /dev/null 2>&1

  if [[ -n "$verbose" ]]; then
    local local_expanded_command="$local_event_command"

    # To preserve single and double quotes
    local local_expanded_command="${local_expanded_command//\'/\\\'}"
    local local_expanded_command="${local_expanded_command//\"/\\\"}"

    # To prevent executions from `` and $() while displaying command
    local local_expanded_command="${local_expanded_command//'$('/'\$('}"
    local local_expanded_command="${local_expanded_command//'`'/'\`'}"

    # The only one way I'm aware of which can replace variables with
    # their values, even SPEs
    local local_expanded_command="$(bash -c "echo \"$local_expanded_command\"")"

    # Notify user about execution
    if [[ "$local_command_type" == 'default' ]]; then
      message --verbose "${local_event_type^} command ($local_expanded_command) ($local_section) executed ${local_command_executed_via}${local_end_of_msg}."
    elif [[ "$local_command_type" == 'lazy' ]]; then
      message --verbose "Lazy $local_event_type command ($local_expanded_command) ($local_section) executed ${local_command_executed_via}${local_end_of_msg}."
    fi
  fi
}

# To convert relative paths to absolute ones
get_realpath(){
  local local_path="$1"
  local IFS='/'

  # 'local' + 'declare -a'
  local -a local_parts_map \
  local_stack_map

  # Append passed path to '$PWD' if it contains relative beginning
  # and does not begin with '~'
  # Or if path begins with '~', then replace symbol with "$HOME" value
  if [[ "$local_path" != '/'* &&
        "$local_path" != '~/'* ]]; then
    local local_path="${PWD}/${local_path}"
  elif [[ "$local_path" == '~/'* ]]; then
    local local_path="${local_path/'~'/"$HOME"}"
  fi

  # Replace double slashes with single ones
  while [[ "$local_path" == *'//'* ]]; do
    local local_path="${local_path//'//'/'/'}"
  done

  # Convert path into associative array
  read -ra local_parts_map <<< "$local_path"

  # Handle levels in relative path
  local local_temp_part
  for local_temp_part in "${local_parts_map[@]}"; do
    case "$local_temp_part" in
    '.' )
      # Skip dot as that means current directory
      continue
    ;;
    '..' )
      # Remove last added element from map
      local local_stack_count="${#local_stack_map[@]}"
      if (( local_stack_count > 0 )); then
        unset local_stack_map[local_stack_count-1]
      fi
    ;;
    * )
      # Otherwise append to stack
      local local_stack_map+=("$local_temp_part")
    esac
  done

  # Should be declared as local outside
  local_get_realpath_result="${local_stack_map[*]}"
}

# To check whether value is boolean or not and simplify it
simplify_bool(){
  local local_value="$1"

  # Return an error if value is not boolean
  if [[ "${local_value,,}" =~ ^('true'|'t'|'yes'|'y'|'1'|'false'|'f'|'no'|'n'|'0')$ ]]; then
    # No need to set value in case it is false
    if [[ "${local_value,,}" =~ ^('true'|'t'|'yes'|'y'|'1')$ ]]; then
      # Should be declared as local outside
      local_simplify_bool_result='1'
    else
      # Should be declared as local outside
      # For cases when 'false' after 'true' appear
      # Without that, 'true' will not be changed to 'false'
      local_simplify_bool_result=''
    fi
  else
    return 1
  fi
}

# To interpret colors/formatting in specified variable using
# ANSI escape sequences
# Needed because handling all escape characters with just 'echo -e'
# may break output
colors_interpret(){
  # Accepts variable names and gets value
  local local_variable_value="${!1}"

  # Disable formatting in the end of value
  local local_variable_value="${local_variable_value}\e[0m"

  # Replace ANSI escape sequences with their interpreted form
  while [[ "$local_variable_value" =~ \\([eE]|[uU]001[bB]|[xX]1[bB]|033)\[[0-9\;]+'m' ]]; do
    local local_ansi_interpretation="$(echo -e "${BASH_REMATCH[0]}")"
    local local_variable_value="${local_variable_value//"${BASH_REMATCH[0]}"/"$local_ansi_interpretation"}"
  done

  # Should be declared as local outside
  local_colors_interpret_result="$local_variable_value"
}

# To shorten paths in messages if possible
shorten_path(){
  # Accepts path as a single argument
  local local_path="$1"

  # Define how to shorten path
  if [[ "$local_path" == "$PWD/"* &&
        "$PWD" != "$HOME" ]]; then
    # E.g. if current directory is '/home/zappex/.config':
    # '/home/zappex/.config/flux.ini' -> 'flux.ini'
    local local_path="${local_path/"$PWD/"/}"
  elif [[ "$local_path" == "$HOME"* ]]; then
    # E.g. if current directory is '/home/zappex':
    # '/home/zappex/.config/flux.ini' -> '~/.config/flux.ini'
    local local_path="${local_path/"$HOME"/'~'}"
  fi

  # Should be declared as local outside
  local_shorten_path_result="$local_path"
}

# To detect whether section is a group or not
section_is_group(){
  local local_section="$1"
  if [[ "$local_section" =~ ^'@'.* ]]; then
    return 0
  else
    return 1
  fi
}

# To get number of line from section using key name
# get_key_line <section> - section line
# get_key_line <section> <key> - key line
get_key_line(){
  local local_section="$1"
  local local_key_name="$2"

  # Get section line if key name is not specified
  if [[ -z "$local_key_name" ]]; then
    local_get_key_line_result="${config_keys_order_map["$local_section"]/' '*/}"
  else
    # Get key line
    local local_temp_key
    for local_temp_key in ${config_keys_order_map["$local_section"]}; do
      if [[ "$local_temp_key" == *".$local_key_name" ]]; then
        # Should be declared as local outside
        local_get_key_line_result="${local_temp_key/'.'*/}"
        return 0
      fi
    done

    # Should be declared as local outside
    local_get_key_line_result='0'
  fi
}

# To use environment variables with previous and focused window info
# in commands from execution related config keys (focus)
export_focus_envvars(){
  export FOCUSED_WINDOW_XID="$window_xid" \
  FOCUSED_PID="$pid" \
  FOCUSED_PROCESS_NAME="$process_name" \
  FOCUSED_PROCESS_OWNER="$process_owner" \
  FOCUSED_PROCESS_OWNER_USERNAME="$process_owner_username" \
  FOCUSED_PROCESS_COMMAND="$process_command" \
  UNFOCUSED_WINDOW_XID="$previous_window_xid" \
  UNFOCUSED_PID="$previous_pid" \
  UNFOCUSED_PROCESS_NAME="$previous_process_name" \
  UNFOCUSED_PROCESS_OWNER="$previous_process_owner" \
  UNFOCUSED_PROCESS_OWNER_USERNAME="$previous_process_owner_username" \
  UNFOCUSED_PROCESS_COMMAND="$previous_process_command"
}

# To use environment variables with previous and focused window info
# in commands from execution related config keys (unfocus)
export_unfocus_envvars(){
  local local_unfocused_window_xid="$1" local_unfocused_pid="$2" local_unfocused_process_name="$3" \
        local_unfocused_process_owner="$4" local_unfocused_process_owner_username="$5" \
        local_unfocused_process_command="$6"

  export FOCUSED_WINDOW_XID="$window_xid" \
  FOCUSED_PID="$pid" \
  FOCUSED_PROCESS_NAME="$process_name" \
  FOCUSED_PROCESS_OWNER="$process_owner" \
  FOCUSED_PROCESS_OWNER_USERNAME="$process_owner_username" \
  FOCUSED_PROCESS_COMMAND="$process_command" \
  UNFOCUSED_WINDOW_XID="$local_unfocused_window_xid" \
  UNFOCUSED_PID="$local_unfocused_pid" \
  UNFOCUSED_PROCESS_NAME="$local_unfocused_process_name" \
  UNFOCUSED_PROCESS_OWNER="$local_unfocused_process_owner" \
  UNFOCUSED_PROCESS_OWNER_USERNAME="$local_unfocused_process_owner_username" \
  UNFOCUSED_PROCESS_COMMAND="$local_unfocused_process_command"
}

# To unset environment variables that were exported to commands
# in execution related config keys
unset_envvars(){
  unset FOCUSED_WINDOW_XID \
  FOCUSED_PID \
  FOCUSED_PROCESS_NAME \
  FOCUSED_PROCESS_OWNER \
  FOCUSED_PROCESS_OWNER_USERNAME \
  FOCUSED_PROCESS_COMMAND \
  UNFOCUSED_WINDOW_XID \
  UNFOCUSED_PID \
  UNFOCUSED_PROCESS_NAME \
  UNFOCUSED_PROCESS_OWNER \
  UNFOCUSED_PROCESS_OWNER_USERNAME \
  UNFOCUSED_PROCESS_COMMAND
}

# Hide/restore error messages, even standart ones which appear directly from Bash
# Source: https://unix.stackexchange.com/a/184807
hide_stderr(){
  exec 3>&2
  exec 2>/dev/null
}
restore_stderr(){
  exec 2>&3
}

# To print output of '--get' option without less as this is optional dependency
# Used via pipe, e.g. "<command> | less_or_echo"
less_or_echo(){
  if command -v less > /dev/null 2>&1; then
    less -FSX
  else
    local local_line
    while read -r local_line || [[ -n "$local_line" ]]; do
      echo "$local_line"
    done
  fi
}

# To check X11 session and crash if unable to connect
check_x11() {
  if [[ -z "$DISPLAY" || -z "$XAUTHORITY" ]]; then
    message --error "Unable to open display!"
    exit 1
  fi
}
