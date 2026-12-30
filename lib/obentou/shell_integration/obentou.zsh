# Tells obentou where prompts, commands and their output begin and end (OSC
# 133), and the directory (OSC 7). In ~/.zshrc, at the end:
#
#   eval "$(obentou shell-integration zsh)"
#
# In tmux, tmux gets them. obentou, outside of it, is told of the commands of each
# pane (OSC 8133), when tmux has the option allow-passthrough.

# The settings can be loaded again and replace the prompt and the hooks. So this
# puts them back each time.
if [[ -o interactive && ( ${TERM_PROGRAM-} == obentou ||
  ( ${TERM_PROGRAM-} == tmux && -n ${TMUX-} && -n ${TMUX_PANE-} ) ) ]]; then
  typeset -g _obentou_prompted=${_obentou_prompted-}
  typeset -g _obentou_prompt_start=$'%{\e]133;A;cl=line\a%}' _obentou_prompt_end=$'%{\e]133;B\a%}'
  typeset -g _obentou_next_start=$'%{\e]133;A;k=s\a%}' _obentou_right_start=$'%{\e]133;A;k=r\a%}'
  typeset -g _obentou_in_tmux= _obentou_running=${_obentou_running-}
  if [[ $TERM_PROGRAM == tmux ]]; then
    _obentou_in_tmux=1
    # tmux takes any A for a new prompt, and old versions do not know its kinds.
    _obentou_next_start=$'%{\e]133;P;k=s\a%}' _obentou_right_start=
  fi
  typeset -g _obentou_output_end=$'%{\e]133;D;%?\a%}'
  typeset -ga precmd_functions preexec_functions

  # Runs before the other hooks, whose output does not belong to the command.
  _obentou_finish() {
    local code=$?
    emulate -L zsh
    if [[ -n $_obentou_in_tmux ]]; then
      _obentou_finish_in_tmux $code
    elif [[ -n $_obentou_prompted ]]; then
      builtin print -rn -- $'\e]133;D;'$code$'\a'
    fi
    _obentou_prompted=1
    _obentou_report_directory
  }

  # tmux can run something for each end of a command. So it is told once, and only
  # of commands that ran.
  _obentou_finish_in_tmux() {
    [[ -n $_obentou_running ]] || return 0
    _obentou_running=
    [[ ${PROMPT_EOL_MARK-} == *$_obentou_output_end* && -o prompt_sp && -o prompt_cr ]] ||
      builtin print -rn -- $'\e]133;D;'$1$'\a'
    _obentou_tell_terminal "D;$TMUX_PANE;$1"
  }

  # tmux passes this on, or drops it. It wants each escape character twice.
  _obentou_tell_terminal() {
    setopt local_options extended_glob
    [[ $TMUX_PANE != %[0-9](#c1,9) ]] ||
      builtin print -rn -- $'\ePtmux;\e\e]8133;'$1$'\a\e\\'
  }

  _obentou_report_directory() {
    emulate -L zsh
    local REPLY
    _obentou_encode $PWD
    builtin print -rn -- $'\e]7;file://'$HOST$REPLY$'\a'
  }

  # Sets REPLY to the bytes of $1, percent-encoded.
  _obentou_encode() {
    emulate -L zsh
    setopt extended_glob no_multibyte
    local MATCH MBEGIN MEND
    REPLY=${1//(#m)[^A-Za-z0-9\/._~-]/%${(l:2::0:)$(([##16]#MATCH))}}
  }

  # The same with at most 4096 bytes, and no part of a character at the end.
  _obentou_encode_start() {
    emulate -L zsh
    setopt extended_glob no_multibyte
    _obentou_encode "${1[1,4096]}"
    (( $#1 > 4096 || $#REPLY > 4096 )) || return 0
    REPLY=${REPLY[1,4096]}
    REPLY=${REPLY%\%[0-9A-F](#c0,1)}
    REPLY=${REPLY%%(\%[89AB][0-9A-F])(#c1,3)}
    REPLY=${REPLY%\%[C-F][0-9A-F]}
  }

  # Runs after the other hooks, which can set another prompt. A script can also
  # put something before the marks.
  _obentou_mark_prompt() {
    [[ -o prompt_percent ]] || return 0
    emulate -L zsh
    PS1=${PS1//$_obentou_prompt_start}
    PS1=$_obentou_prompt_start${PS1//$_obentou_prompt_end}$_obentou_prompt_end
    _obentou_mark_other_prompt PS2 $_obentou_next_start
    # Two names have one text, but the one that nobody has set looks empty.
    local name
    for name in RPS1 RPROMPT RPS2 RPROMPT2; do
      _obentou_mark_other_prompt $name $_obentou_right_start
    done
    # A hook that was added later runs before this one from the next time on.
    [[ $precmd_functions[-1] == _obentou_mark_prompt ]] ||
      precmd_functions=(${precmd_functions:#_obentou_mark_prompt} _obentou_mark_prompt)
    _obentou_mark_output_end
  }

  # Marks the prompt in the variable $1 as no part of what the user types. One that
  # does not exist must not get marks: zsh would draw it.
  _obentou_mark_other_prompt() {
    local text=${(P)1}
    [[ -n $text && -n $2 ]] || return 0
    text=${text//$2}
    text=${text//$_obentou_prompt_end}
    typeset -g $1=${text:+$2$text$_obentou_prompt_end}
  }

  # When the output has no line break at its end, zsh shows a mark after it, before
  # any hook runs. So the end of the output is told in that mark, which zsh
  # prints for every prompt. Another zsh must not get it from the environment:
  # its first prompt would end the command that has started it.
  _obentou_mark_output_end() {
    local mark=${PROMPT_EOL_MARK-%B%S%#%s%b}
    mark=${mark//$_obentou_output_end}
    [[ -n $_obentou_in_tmux && -z $_obentou_running ]] || mark=$_obentou_output_end$mark
    typeset -g +x PROMPT_EOL_MARK=$mark
  }

  _obentou_start() {
    emulate -L zsh
    if [[ -n $_obentou_in_tmux ]]; then
      local REPLY text
      _obentou_running=1
      _obentou_mark_output_end
      _obentou_encode_start "$1"
      text=$REPLY
      _obentou_encode_start "$PWD"
      _obentou_tell_terminal "C;$TMUX_PANE;$text;$REPLY"
    fi
    builtin print -rn -- $'\e]133;C\a'
  }

  precmd_functions=(_obentou_finish "${precmd_functions[@]:#_obentou_*}" _obentou_mark_prompt)
  preexec_functions=("${preexec_functions[@]:#_obentou_*}" _obentou_start)
fi
