#!/bin/bash
#
#   Script for individually working with a log file
#   Author: Filip LANGER
#   Contact: filip.langer@group.one

#   CHANGELOG:
#       04.12.2026 - Fixed missing default value for persist_mode
#       03.11.2026 - Updated timestamp for usage multiple timestamp formats
#       06.10.2026 - Updated timestamp for usage seconds only as optional
#               - Added Persist mode (24h)
#       16.07.2026 - Fixed problem with a condition to trigger incident
#               Changed validation proces of contains a error
#       14.07.2026 - First version

#   variables
tmp_file="/tmp/check_log_file.tmp";
tmp_log_file="/tmp/check_log_file_lines.tmp";
tmp_log_last_seen="/tmp/check_log_file_last.tmp";
log_file="${1}";
last_lines="${2}";
strings_to_check="${3}";
names_of_check="${4}";
persist_mode="${5:-false}"
persist_time=$(date -d '24 hours ago' +%s);
output="Log file checker - file ${log_file}";


#   functions
function error() {
    #   inputs values
    #   $1  string  message

    echo "${1}";
    exit 2;
}

function warning() {
    #   inputs values
    #   $1  string  message
    echo "${1}";
    exit 1;
}

function check() {
    #   no inputs

    if [[ -f "${tmp_file}" ]];
    then
        rm ${tmp_file};
    fi;

    if [[ ! -f "${log_file}" ]];
    then
        error "Log file not found [${log_file}]!";
    fi;

    # define the arrays
    IFS='|' read -ra strings <<< "${strings_to_check}"; 
    if [[ $? -gt 0 ]]; 
    then 
        error "Error while convert string_to_check into array!"; 
    fi; 
    
    IFS='|' read -ra names <<< "${names_of_check}"; 
    if [[ $? -gt 0 ]]; 
    then 
        error "Error while convert names_of_check into array!"; 
    fi;

    # check same number of elements
    if (( ${#strings[@]} != ${#names[@]} ));
    then
        error "Error array have different number of elements!";
    fi;

    # create temp files for last record
    for ((i=0; i<${#strings[@]}; i++)); do
        if [[ ! -f "${tmp_log_last_seen}_${i}" ]];
        then
            touch ${tmp_log_last_seen}_${i};
        fi;
    done;
}

function prepare_outputs() {
    #   no inputs

    tail -n ${last_lines} ${log_file} > ${tmp_log_file};

    for ((i=0; i<${#strings[@]}; i++)); do
        local string_to_search="${strings[i]}";
        local name_of_check="${names[i]}";

        if [[ $(cat ${tmp_log_file} | grep -iF "${string_to_search}" | wc -l) -gt 0 ]];
        then
            local last_message="$(grep -B 1 -iF -- "${string_to_search}" "${tmp_log_file}" | tail -n 2 | grep -Eo '[0-9]{4}-[0-9]{2}-[0-9]{2}[ T][0-9]{2}:[0-9]{2}(:[0-9]{2}(\.[0-9]+)?)?(Z|[+-][0-9]{2}:[0-9]{2})?|[0-9]{2}\.[0-9]{2}\.[0-9]{4}( - |[ T])[0-9]{2}:[0-9]{2}(:[0-9]{2})?' | tail -n 1 | sed -E 's/^([0-9]{2})\.([0-9]{2})\.([0-9]{4})( - |[ T])/\3-\2-\1 /')"
            if [[ ! -s "${tmp_log_last_seen}_${i}" ]];
            then
                #   if file is blank
                local last_saved_message="16.9.1989-21:30:33";
            else
                local last_saved_message="$(cat ${tmp_log_last_seen}_${i})";
            fi;


            if [[ ! -z "${last_saved_message}" ]];
            then
                if [[ "$(echo ${last_message} | grep -F "${last_saved_message}" | wc -l)" -eq 0 ]];
                then
                    echo "${last_message}" > ${tmp_log_last_seen}_${i};
                    echo "${name_of_check}" >> ${tmp_file};
                else
                    # persist mode 24h
                    if ${persist_mode}; 
                    then
                        if [[ $(date -d "${last_message}" +%s) > ${persist_time} ]];
                        then
                            echo "${last_message}" > ${tmp_log_last_seen}_${i};
                            echo "${name_of_check}" >> ${tmp_file};
                        fi;
                    fi;
                fi;
            fi;
        fi;    
    done;
}

function check_outputs() {
    #   no inputs

    info_text="";
    end_code=0;

    for ((i=0; i<${#strings[@]}; i++)); do
        local string_to_search="${strings[i]}";
        local name_of_check="${names[i]}";

        if [[ -f "${tmp_file}" ]];
        then
            if [[ $(cat ${tmp_file} | grep "${name_of_check}" | wc -l) -gt 0 ]];
            then
                info_text="${info_text} FOUND in log file [${name_of_check}]!";
                end_code=2;
            fi;
        fi;
    done;        

    case "${end_code}" in
        0)
            output="${output} OK: No problems found.";
        ;;

        1)
            warning "${output} WARNING: ${info_text}";
        ;;

        *)
            error "${output} CRITICAL: ${info_text}";
        ;;
    esac;    

    echo ${output};    
}


#   check body
check;
prepare_outputs;
check_outputs;

exit;
