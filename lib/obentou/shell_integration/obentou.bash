# Tells obentou where prompts, commands and their output begin and end (OSC
# 133), and the directory (OSC 7). In ~/.bashrc, at the end:
#
#   eval "$(obentou shell-integration bash)"
#
# In tmux, tmux gets them. obentou, outside of it, is told of the commands of each
# pane (OSC 8133), when tmux has the option allow-passthrough.

# The settings can be loaded again and replace the prompt and its commands. So
# this adds what is missing each time.
if [[ $- == *i* && (${TERM_PROGRAM-} == obentou ||
  (${TERM_PROGRAM-} == tmux && -n ${TMUX-} && -n ${TMUX_PANE-})) ]]; then
  _obentou_prompted=${_obentou_prompted-}
  _obentou_prompt_start='\[\e]133;A;cl=line\a\]'
  _obentou_next_start='\[\e]133;A;k=s\a\]'
  _obentou_prompt_end='\[\e]133;B\a\]'
  _obentou_output_start='\e]133;C\a'

  _obentou_running=${_obentou_running-}
  _obentou_history=${_obentou_history-}
  _obentou_report=
  if [[ $TERM_PROGRAM == tmux ]]; then
    # tmux takes any A for a new prompt, and old versions do not know its kinds.
    _obentou_next_start='\[\e]133;P;k=s\a\]'
    # Part of PS0, which older versions do not have. The second half shows nothing
    # and notes in this shell that a command runs.
    if ((BASH_VERSINFO[0] > 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 4))); then
      _obentou_report='$(_obentou_report_start 2>/dev/null)${PS0:0:$((_obentou_running=1,0))}'
    fi
  fi

  # Runs before the commands of the user, which get the same exit status.
  _obentou_finish() {
    local code=$?
    # tmux can run something for each end of a command. So it is only told of
    # commands that ran, if that is known.
    if [[ -n $_obentou_running ]]; then
      _obentou_running=
      builtin printf '\033]133;D;%s\007' "$code"
      _obentou_tell_terminal "D;$TMUX_PANE;$code"
    elif [[ -n $_obentou_prompted && -z $_obentou_report ]]; then
      builtin printf '\033]133;D;%s\007' "$code"
    fi
    _obentou_prompted=1
    _obentou_report_directory
    return "$code"
  }

  _obentou_report_directory() {
    local encoded
    _obentou_encode "$PWD"
    builtin printf '\033]7;file://%s%s\007' "${HOSTNAME-}" "$encoded"
  }

  # Sets the variable encoded to the bytes of $1, percent-encoded. Stops when it
  # has $2 bytes. Short pieces, as bash copies all of a text for each change.
  _obentou_encode() {
    local LC_ALL=C start piece safe code
    encoded=
    for ((start = 0; start < ${#1} && ${#encoded} <= ${2:-${#1} * 3}; start += 64)); do
      piece=${1:start:64}
      while [[ $piece == *[!A-Za-z0-9/._~-]* ]]; do
        safe=${piece%%[!A-Za-z0-9/._~-]*}
        piece=${piece:${#safe}}
        # Old versions give bytes above 127 as negative numbers.
        builtin printf -v code '%d' "'${piece:0:1}"
        builtin printf -v code '%%%02X' "$((code & 255))"
        encoded+=$safe$code
        piece=${piece:1}
      done
      encoded+=$piece
    done
  }

  # The same with at most 4096 bytes, and no part of a character at the end.
  _obentou_encode_start() {
    local LC_ALL=C count
    _obentou_encode "${1:0:4096}" 4096
    ((${#1} > 4096 || ${#encoded} > 4096)) || return 0
    encoded=${encoded:0:4096}
    [[ $encoded != *% ]] || encoded=${encoded%?}
    [[ $encoded != *%? ]] || encoded=${encoded%??}
    for count in 1 2 3; do
      [[ $encoded != *%[89AB]? ]] || encoded=${encoded%???}
    done
    [[ $encoded != *%[C-F]? ]] || encoded=${encoded%???}
  }

  # tmux passes this on, or drops it. It wants each escape character twice.
  _obentou_tell_terminal() {
    [[ $TMUX_PANE != %[0-9]* || ${TMUX_PANE#%} == *[!0-9]* || ${#TMUX_PANE} -gt 10 ]] ||
      builtin printf '\033Ptmux;\033\033]8133;%s\007\033\\' "$1"
  }

  # Runs in a subshell, just before a command.
  _obentou_report_start() {
    local text encoded
    _obentou_find_command
    _obentou_encode_start "$text"
    text=$encoded
    _obentou_encode_start "$PWD"
    _obentou_tell_terminal "C;$TMUX_PANE;$text;$encoded"
  }

  # Sets the variable text to the command that was typed. Only the history knows
  # it. When it is not there, on purpose, it is empty and not the one before it.
  _obentou_find_command() {
    local entry before=0 number control=:${HISTCONTROL-}: pattern='^ *([0-9]+)[ *] '
    text=
    [[ -o history ]] || return 0
    [[ ! $_obentou_history =~ $pattern ]] || before=${BASH_REMATCH[1]}
    entry=$(_obentou_last_in_history)
    [[ $entry =~ $pattern ]] || return 0
    number=${BASH_REMATCH[1]}
    if ((before > 0 && number != before + 1)); then
      # Settings for repeated commands can leave the number as it was.
      if [[ $control != *:erasedups:* || $entry == "$_obentou_history" ]]; then
        ((number == before)) || return 0
        [[ $control == *:ignoredups:* || $control == *:erasedups:* ]] || return 0
        [[ $control != *:ignorespace:* && $control != *:ignoreboth:* && -z ${HISTIGNORE-} ]] || return 0
      fi
    fi
    text=${entry:${#BASH_REMATCH[0]}}
  }

  _obentou_last_in_history() {
    local HISTTIMEFORMAT= entry
    entry=$(builtin history 1)
    builtin printf '%s' "${entry:0:4200}"
  }

  # Runs after them, since they can set another prompt. A script can also put
  # something before the marks.
  _obentou_mark_prompt() {
    PS1=${PS1//"$_obentou_prompt_start"/}
    PS1=$_obentou_prompt_start${PS1//"$_obentou_prompt_end"/}$_obentou_prompt_end
    # The prompt of continued lines is no part of what the user types.
    PS2=${PS2-}
    PS2=${PS2//"$_obentou_next_start"/}
    PS2=${PS2//"$_obentou_prompt_end"/}
    PS2=${PS2:+$_obentou_next_start$PS2$_obentou_prompt_end}
    [[ -z $_obentou_report ]] || _obentou_prepare_report
  }

  # Without the option promptvars, the shell would show it.
  _obentou_prepare_report() {
    PS0=${PS0-}
    PS0=${PS0//"$_obentou_report"/}
    if builtin shopt -q promptvars; then
      PS0=$_obentou_report$PS0
      _obentou_history=$(_obentou_last_in_history 2>/dev/null)
    fi
  }

  # Versions before 5.1 run only the first element of an array.
  if ((BASH_VERSINFO[0] > 5 || (BASH_VERSINFO[0] == 5 && BASH_VERSINFO[1] >= 1))) &&
    [[ $(builtin declare -p PROMPT_COMMAND 2>/dev/null) == 'declare -a'* ]]; then
    [[ ${PROMPT_COMMAND[*]-} == *_obentou_finish* ]] || PROMPT_COMMAND=(_obentou_finish "${PROMPT_COMMAND[@]}")
    [[ ${PROMPT_COMMAND[*]} == *_obentou_mark_prompt* ]] || PROMPT_COMMAND+=(_obentou_mark_prompt)
  else
    # Lines, as the command can end with a semicolon or a comment.
    [[ ${PROMPT_COMMAND-} == *_obentou_finish* ]] || PROMPT_COMMAND="_obentou_finish
${PROMPT_COMMAND-}"
    [[ $PROMPT_COMMAND == *_obentou_mark_prompt* ]] || PROMPT_COMMAND+="
_obentou_mark_prompt"
  fi
  # Shells started from this one do not have the functions.
  export -n PROMPT_COMMAND

  # Older versions, as the one of macOS, cannot tell when a command begins.
  if ((BASH_VERSINFO[0] > 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 4))); then
    [[ ${PS0-} == *"$_obentou_output_start"* ]] || PS0=$_obentou_output_start${PS0-}
  fi
fi
