# Tells obentou where prompts, commands and their output begin and end (OSC
# 133), and the directory (OSC 7). In ~/.bashrc, at the end:
#
#   eval "$(obentou shell-integration bash)"

# The settings can be loaded again and replace the prompt and its commands. So
# this adds what is missing each time.
if [[ $- == *i* && ${TERM_PROGRAM-} == obentou ]]; then
  _obentou_prompted=${_obentou_prompted-}
  _obentou_prompt_start='\[\e]133;A;cl=line\a\]'
  _obentou_next_start='\[\e]133;A;k=s\a\]'
  _obentou_prompt_end='\[\e]133;B\a\]'
  _obentou_output_start='\e]133;C\a'

  # Runs before the commands of the user, which get the same exit status.
  _obentou_finish() {
    local code=$?
    [[ -z $_obentou_prompted ]] || builtin printf '\033]133;D;%s\007' "$code"
    _obentou_prompted=1
    _obentou_report_directory
    return "$code"
  }

  _obentou_report_directory() {
    local LC_ALL=C directory=$PWD encoded= character code
    if [[ $directory == *[!A-Za-z0-9/._~-]* ]]; then
      while [[ -n $directory ]]; do
        character=${directory:0:1}
        directory=${directory:1}
        if [[ $character == [!A-Za-z0-9/._~-] ]]; then
          # Old versions give bytes above 127 as negative numbers.
          builtin printf -v code '%d' "'$character"
          builtin printf -v character '%%%02X' "$((code & 255))"
        fi
        encoded+=$character
      done
      directory=$encoded
    fi
    builtin printf '\033]7;file://%s%s\007' "${HOSTNAME-}" "$directory"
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
