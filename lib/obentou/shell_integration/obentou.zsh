# Tells obentou where prompts, commands and their output begin and end (OSC
# 133), and the directory (OSC 7). In ~/.zshrc, at the end:
#
#   eval "$(obentou shell-integration zsh)"

if [[ -o interactive && ${TERM_PROGRAM-} == obentou && -z ${_obentou_loaded-} ]]; then
  typeset -g _obentou_loaded=1 _obentou_prompted=
  typeset -g _obentou_prompt_start=$'%{\e]133;A;cl=line\a%}' _obentou_prompt_end=$'%{\e]133;B\a%}'
  typeset -ga precmd_functions preexec_functions

  # Runs before the other hooks, whose output does not belong to the command.
  _obentou_finish() {
    local code=$?
    emulate -L zsh
    [[ -z $_obentou_prompted ]] || builtin print -rn -- $'\e]133;D;'$code$'\a'
    _obentou_prompted=1
    _obentou_report_directory
  }

  _obentou_report_directory() {
    emulate -L zsh
    setopt extended_glob no_multibyte
    local MATCH MBEGIN MEND
    local directory=${PWD//(#m)[^A-Za-z0-9\/._~-]/%${(l:2::0:)$(([##16]#MATCH))}}
    builtin print -rn -- $'\e]7;file://'$HOST$directory$'\a'
  }

  # Runs after the other hooks, which can set another prompt. A script can also
  # put something before the marks.
  _obentou_mark_prompt() {
    [[ -o prompt_percent ]] || return 0
    emulate -L zsh
    PS1=${PS1//$_obentou_prompt_start}
    PS1=$_obentou_prompt_start${PS1//$_obentou_prompt_end}$_obentou_prompt_end
    # A hook that was added later runs before this one from the next time on.
    [[ $precmd_functions[-1] == _obentou_mark_prompt ]] ||
      precmd_functions=(${precmd_functions:#_obentou_mark_prompt} _obentou_mark_prompt)
  }

  _obentou_start() {
    builtin print -rn -- $'\e]133;C\a'
  }

  precmd_functions=(_obentou_finish "${precmd_functions[@]}" _obentou_mark_prompt)
  preexec_functions+=(_obentou_start)
fi
