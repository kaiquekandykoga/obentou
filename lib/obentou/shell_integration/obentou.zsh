# Tells obentou where prompts, commands and their output begin and end (OSC
# 133), and the directory (OSC 7). In ~/.zshrc, at the end:
#
#   eval "$(obentou shell-integration zsh)"

# The settings can be loaded again and replace the prompt and the hooks. So this
# puts them back each time.
if [[ -o interactive && ${TERM_PROGRAM-} == obentou ]]; then
  typeset -g _obentou_prompted=${_obentou_prompted-}
  typeset -g _obentou_prompt_start=$'%{\e]133;A;cl=line\a%}' _obentou_prompt_end=$'%{\e]133;B\a%}'
  typeset -g _obentou_next_start=$'%{\e]133;A;k=s\a%}' _obentou_right_start=$'%{\e]133;A;k=r\a%}'
  typeset -g _obentou_output_end=$'%{\e]133;D;%?\a%}'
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
    [[ -n $text ]] || return 0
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
    typeset -g +x PROMPT_EOL_MARK=$_obentou_output_end${mark//$_obentou_output_end}
  }

  _obentou_start() {
    builtin print -rn -- $'\e]133;C\a'
  }

  precmd_functions=(_obentou_finish "${precmd_functions[@]:#_obentou_*}" _obentou_mark_prompt)
  preexec_functions=("${preexec_functions[@]:#_obentou_*}" _obentou_start)
fi
