--[[
Copyright (c) 2014, Seth VanHeulen
All rights reserved.
Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are
met:
1. Redistributions of source code must retain the above copyright
notice, this list of conditions and the following disclaimer.
2. Redistributions in binary form must reproduce the above copyright
notice, this list of conditions and the following disclaimer in the
documentation and/or other materials provided with the distribution.
3. Neither the name of the copyright holder nor the names of its
contributors may be used to endorse or promote products derived from
this software without specific prior written permission.
THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS
IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED
TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A
PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED
TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF
LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING
NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
--]]

-- addon information

_addon.name = 'boxdestroyer_auto'
_addon.version = '0.1.5-experimental'
_addon.command = 'boxdestroyer_auto'
_addon.commands = {'boxdestroyer_auto', 'bda'}
_addon.author = 'Seth VanHeulen (Acacia@Odin)'

-- modules

require('pack')
require('tables')
require('chat')
local packets = require('packets')

-- Automation is opt-in. Enable with //bda_auto auto on.
local auto_enabled = false
local auto_box_id = nil
local auto_phase = nil
local auto_guesses = 0
local auto_hint_done = false
local auto_result_seen = false
local auto_release_seen = false
local auto_token = 0
local auto_last_chances = nil
local auto_choice_sent = false
local auto_reopen_scheduled = false
local auto_msg_seen = false
local auto_reset -- défini plus bas
local auto_debug = false
local auto_block = true -- bloque le menu 0x034 du coffre pendant l'automatisation
local sniff_start -- défini plus bas
local sniff_phase, sniff_base, sniff_new = nil, {}, {}
local AUTO_MAX_GUESSES = 6

-- Noms de coffre reconnus (ajout possible en jeu : //bda name <nom exact>)
local CASKET_NAMES = {['Treasure Casket'] = true}
local function is_casket(mob)
    return mob ~= nil and mob.name ~= nil and CASKET_NAMES[mob.name] == true
end

-- Optional Windower text window. The solver still works if this library is unavailable.
local ok_texts, texts = pcall(require, 'texts')
local window = nil
local window_visible = true
local active_box_id = nil
local last_chances = nil
local last_recommendation = nil

-- load message constants

messages, offsets = unpack(require('messages'))

-- config

config = require('config')
defaults = {
    HighlightResult = false,
    HighlightColor = 36,
    DisplayRemainingCombinations = false,
}
defaults.ShowWindow = true
defaults.WindowX = 400
defaults.WindowY = 250
defaults.ShowCandidatesInChat = false
settings = config.load(defaults)
window_visible = settings.ShowWindow ~= false

if ok_texts then
    local initial_text = 'BoxDestroyer Advanced\nEn attente d’un coffre marron...'
    local text_settings = {
        pos = {x = settings.WindowX or 400, y = settings.WindowY or 250},
        bg = {visible = true, alpha = 210, red = 20, green = 20, blue = 20},
        flags = {draggable = true},
        padding = 8,
        text = {
            font = 'Consolas', size = 10, alpha = 255,
            red = 235, green = 235, blue = 235,
            stroke = {width = 1, alpha = 220, red = 0, green = 0, blue = 0},
        },
    }
    local ok, obj = pcall(texts.new, initial_text, text_settings)
    if ok then
        window = obj
        if window_visible then pcall(function() window:show() end) end
    end
end

-- global constants

default = {
    10, 11, 12, 13, 14, 15, 16, 17, 18, 19,
    20, 21, 22, 23, 24, 25, 26, 27, 28, 29,
    30, 31, 32, 33, 34, 35, 36, 37, 38, 39,
    40, 41, 42, 43, 44, 45, 46, 47, 48, 49,
    50, 51, 52, 53, 54, 55, 56, 57, 58, 59,
    60, 61, 62, 63, 64, 65, 66, 67, 68, 69,
    70, 71, 72, 73, 74, 75, 76, 77, 78, 79,
    80, 81, 82, 83, 84, 85, 86, 87, 88, 89,
    90, 91, 92, 93, 94, 95, 96, 97, 98, 99
}

observed_default = {
    ['second_even_odd'] = false,
    ['first_even_odd'] = false,
    ['range'] = false,
    ['equal'] = false,
    ['second_multiple'] = false,
    ['first_multiple'] = false,
    ['thief_tools_active'] = false
}

thief_tools = {[1022] = true}

-- global variables

box = {}
observed = {}
zone_id = windower.ffxi.get_info().zone

-- filter helper functions

function greater_less(id, greater, num)
    local new = {}
    for _,v in pairs(box[id]) do
        if greater and v > num or not greater and v < num then
            table.insert(new, v)
        end
    end
    return new
end

function even_odd(id, div, rem)
    local new = {}
    for _,v in pairs(box[id]) do
        if (math.floor(v / div) % 2) == rem then
            table.insert(new, v)
        end
    end
    return new
end

function equal(id, first, num)
    local new = {}
    for _,v in pairs(box[id]) do
        if first and math.floor(v / 10) == num or not first and (v % 10) == num then
            table.insert(new, v)
        end
    end
    return new
end

function exclusive_mean(counts)
    total = 0
    for _,v in pairs(counts) do
        total = total + v
    end
    weighted_mean = 0
    for _,v in pairs(counts) do
        weighted_mean = weighted_mean + (total - v) * v / total
    end
    return weighted_mean
end

function calculate_odds(id,chances)
    local reductions = {}
    if not observed[id].first_even_odd then
        local counter = {0}
        counter[0] = 0
        for _,v in pairs(box[id]) do
            counter[math.floor(v / 10) % 2] = counter[math.floor(v / 10) % 2] + 1
        end
        reductions[#reductions+1] = exclusive_mean(counter)
    end
    if not observed[id].second_even_odd then
        local counter = {0}
        counter[0] = 0
        for _,v in pairs(box[id]) do
            counter[v % 2] = counter[v % 2] + 1
        end
        reductions[#reductions+1] = exclusive_mean(counter)
    end
    if not observed[id].range then
        local new = {}
        local reduction = 0
        for i,v in pairs(box[id]) do
            new[i] = 0
            for _,m in pairs(box[id]) do
                if m-v > 16 then break end
                new[i] = new[i] + math.max(16-math.abs(m - v),0)^2/256
            end
            reduction = reduction + (#box[id] - new[i])/#box[id]
        end
        
        reductions[#reductions+1] = reduction
    end
    if not observed[id].equal then
        local counter = {0,0,0,0,0,0,0,0,0}
        counter[0] = 0
        local eliminated = {0,0,0,0,0,0,0,0,0}
        eliminated[0] = 0
        for _,v in pairs(box[id]) do
            counter[math.floor(v / 10)] = counter[math.floor(v / 10)] + 1/2
            counter[v % 10] = counter[v % 10] + 1/2
            for i = 0,9 do
                if i ~= v % 10 and i ~= math.floor(v / 10) then
                    eliminated[i] = eliminated[i] + 1
                end
            end
        end
        
        reduction = 0
        for i,v in pairs(counter) do
            reduction = reduction + eliminated[i] * v / #box[id]
        end
        
        reductions[#reductions+1] = reduction
    end
    if not observed[id].second_multiple then
        local counter = {0,0,0,0,0,0,0,0,0}
        counter[0] = 0
        for _,v in pairs(box[id]) do
            counter[v % 10] = counter[v % 10] + 1
        end
        
        local weights = {
            counter[0]   + counter[1]/2 + counter[2]/3,
            counter[1]/2 + counter[2]/3 + counter[3]/3,
            counter[2]/3 + counter[3]/3 + counter[4]/3,
            counter[3]/3 + counter[4]/3 + counter[5]/3,
            counter[4]/3 + counter[5]/3 + counter[6]/3,
            counter[5]/3 + counter[6]/3 + counter[7]/3,
            counter[6]/3 + counter[7]/3 + counter[8]/2,
            counter[7]/3 + counter[8]/2 + counter[9]
        }
        
        local eliminated = {
            counter[3] + counter[4] + counter[5] + counter[6] + counter[7] + counter[8] + counter[9],
            counter[0] + counter[4] + counter[5] + counter[6] + counter[7] + counter[8] + counter[9],
            counter[0] + counter[1] + counter[5] + counter[6] + counter[7] + counter[8] + counter[9],
            counter[0] + counter[1] + counter[2] + counter[6] + counter[7] + counter[8] + counter[9],
            counter[0] + counter[1] + counter[2] + counter[3] + counter[7] + counter[8] + counter[9],
            counter[0] + counter[1] + counter[2] + counter[3] + counter[4] + counter[8] + counter[9],
            counter[0] + counter[1] + counter[2] + counter[3] + counter[4] + counter[5] + counter[9],
            counter[0] + counter[1] + counter[2] + counter[3] + counter[4] + counter[5] + counter[6]
        }
        
        local reduction = 0
        for i,v in pairs(weights) do
            reduction = reduction + eliminated[i] * v / #box[id]
        end
        
        reductions[#reductions + 1] = reduction
    end
    if not observed[id].first_multiple then
        local counter = {0,0,0,0,0,0,0,0,0}
        for _,v in pairs(box[id]) do
            counter[math.floor(v / 10)] = counter[math.floor(v / 10)] + 1
        end
        
        local weights = {
            counter[1]   + counter[2]/2 + counter[3]/3,
            counter[2]/2 + counter[3]/3 + counter[4]/3,
            counter[3]/3 + counter[4]/3 + counter[5]/3,
            counter[4]/3 + counter[5]/3 + counter[6]/3,
            counter[5]/3 + counter[6]/3 + counter[7]/3,
            counter[6]/3 + counter[7]/3 + counter[8]/2,
            counter[7]/3 + counter[8]/2 + counter[9]
        }
        
        local eliminated = {
            counter[4] + counter[5] + counter[6] + counter[7] + counter[8] + counter[9],
            counter[1] + counter[5] + counter[6] + counter[7] + counter[8] + counter[9],
            counter[1] + counter[2] + counter[6] + counter[7] + counter[8] + counter[9],
            counter[1] + counter[2] + counter[3] + counter[7] + counter[8] + counter[9],
            counter[1] + counter[2] + counter[3] + counter[4] + counter[8] + counter[9],
            counter[1] + counter[2] + counter[3] + counter[4] + counter[5] + counter[9],
            counter[1] + counter[2] + counter[3] + counter[4] + counter[5] + counter[6]
        }
                
        local reduction = 0
        for i,v in pairs(weights) do
            reduction = reduction + eliminated[i] * v / #box[id]
        end
        
        reductions[#reductions + 1] = reduction
    end
    
    local expected_examine_value = 0
    if #reductions > 0 then
        for _,v in pairs(reductions) do
            expected_examine_value = expected_examine_value + v/#reductions
        end
    end
        
    local optimal_guess = math.ceil(#box[id] / 2)
    
    local expected_guess_value = 2*optimal_guess - 2*optimal_guess^2 / #box[id] + 2*optimal_guess/#box[id] - 1 / #box[id]
        
    return expected_examine_value, expected_guess_value
end

-- Advanced display and command helpers
local function get_candidates(id)
    if not id or not box[id] then return {} end
    return box[id]
end

local function make_candidate_text(id, limit)
    local candidates = get_candidates(id)
    if #candidates == 0 then return 'Aucune combinaison connue.' end
    local shown = {}
    for i = 1, math.min(#candidates, limit or 24) do
        shown[#shown + 1] = tostring(candidates[i])
    end
    local result = table.concat(shown, ' ')
    if #candidates > #shown then
        result = result .. (' ... (+%d)'):format(#candidates - #shown)
    end
    return result
end

local function update_window(id, chances, recommendation)
    if not window then return end
    local candidates = get_candidates(id)
    local title = 'BoxDestroyer Advanced'
    local lines = {title}
    if id and #candidates > 0 then
        lines[#lines + 1] = ('Coffre ID: %s'):format(tostring(id))
        lines[#lines + 1] = ('Essais restants: %s'):format(chances and tostring(chances) or '?')
        lines[#lines + 1] = ('Combinaisons: %d'):format(#candidates)
        if recommendation then lines[#lines + 1] = 'Conseil: ' .. recommendation end
        lines[#lines + 1] = 'Candidats: ' .. make_candidate_text(id, 12)
        lines[#lines + 1] = '//bda list pour tout afficher'
    else
        lines[#lines + 1] = 'En attente d’un coffre marron...'
        lines[#lines + 1] = '//bda help pour les commandes'
    end
    pcall(function() window:text(table.concat(lines, '\n')) end)
    if window_visible then pcall(function() window:show() end) else pcall(function() window:hide() end) end
end

local function print_status(id)
    id = id or active_box_id
    if not id or not box[id] then
        windower.add_to_chat(207, '[BoxDestroyer] Aucun coffre suivi actuellement.')
        return
    end
    windower.add_to_chat(207, ('[BoxDestroyer] Coffre %s : %d combinaison(s).'):format(tostring(id), #box[id]))
    windower.add_to_chat(207, '[BoxDestroyer] ' .. make_candidate_text(id, 90))
end

local function reset_solver(id, reset_all)
    if not reset_all then id = id or active_box_id end
    if id and not reset_all then
        box[id] = table.copy(default)
        observed[id] = table.copy(observed_default)
        active_box_id = id
        last_recommendation = nil
        windower.add_to_chat(207, ('[BoxDestroyer] Résolution réinitialisée pour le coffre %s.'):format(tostring(id)))
        update_window(id, last_chances, nil)
    else
        box = {}
        observed = {}
        active_box_id = nil
        last_chances = nil
        windower.add_to_chat(207, '[BoxDestroyer] Tous les suivis ont été réinitialisés.')
        update_window(nil, nil, nil)
    end
end

local function show_help()
    windower.add_to_chat(207, '[BoxDestroyer] Commandes : //bda help | show | hide | toggle | status | list | reset | on | off | name <nom> | debug | block | sniff')
    windower.add_to_chat(207, '[BoxDestroyer] //bda reset all : réinitialise tous les coffres suivis.')
    windower.add_to_chat(207, '[BoxDestroyer] Le solveur recommande les essais ; il ne saisit jamais de combinaison à ta place.')
end

-- display helper function

function display(id, chances)
    if not box[id] or #box[id] == 0 then
        windower.add_to_chat(207, '[BoxDestroyer] Aucun candidat restant : vérifie les indices ou réinitialise avec //bda reset.')
        update_window(id, chances, 'vérifier les indices')
        return
    end
    active_box_id = id
    last_chances = chances

    if settings.DisplayRemainingCombinations or settings.ShowCandidatesInChat then
        windower.add_to_chat(207, '[BoxDestroyer] Possibilités : ' .. make_candidate_text(id, 90))
    end

    local probability = math.min(100, math.floor(100 * (math.pow(2, chances) - 1) / #box[id]))
    local remaining = math.floor(#box[id] / math.pow(2, chances - 1))
    if remaining == 0 then remaining = 1 end

    local guess_number = box[id][math.ceil(#box[id] / 2)]
    if chances == 1 and observed[id].equal then
        for _,v in pairs(box[id]) do
            if math.floor(v/10) == v%10 then guess_number = v break end
        end
    end

    local clue_value, guess_value = calculate_odds(id, chances)
    local recommendation
    if clue_value > guess_value and remaining ~= 1 and chances ~= 1 then
        recommendation = 'examiner la serrure'
    else
        recommendation = ('essayer %02d (%d%%)'):format(guess_number, probability)
    end
    last_recommendation = recommendation
    local formatted = settings.HighlightResult and recommendation:color(settings.HighlightColor) or recommendation
    windower.add_to_chat(207, '[BoxDestroyer] Conseil : ' .. formatted .. ' | ' .. #box[id] .. ' combinaison(s) restante(s).')
    update_window(id, chances, recommendation)
end

-- ID obtaining helper function
function get_id(zone_id,str)
    if not messages or not messages[zone_id] or not offsets[str] then return nil end
    return messages[zone_id] + offsets[str]
end

-- event callback functions

function check_incoming_chunk(id, original, modified, injected, blocked)
    if id == 0x0A then
        zone_id = original:unpack('H', 49)
        box = {}
        observed = {}
        active_box_id = nil
        last_chances = nil
        update_window(nil, nil, nil)
    elseif messages and messages[zone_id] then
        if id == 0x0B then
            box = {}
            observed = {}
            active_box_id = nil
            last_chances = nil
            update_window(nil, nil, nil)
        elseif id == 0x2A then
            local box_id = original:unpack('I', 5)
            local param0 = original:unpack('I', 9)
            local param1 = original:unpack('I', 13)
            local param2 = original:unpack('I', 17)
            local message_id = original:unpack('H', 27) % 0x8000
            
            if box[box_id] == nil then
                box[box_id] = table.copy(default)
            end
            if observed[box_id] == nil then
                observed[box_id] = table.copy(observed_default)
            end
            
            if get_id(zone_id,'greater_less') == message_id then
                box[box_id] = greater_less(box_id, param1 == 0, param0)
            elseif get_id(zone_id,'second_even_odd') == message_id then
                -- tells whether the second digit is even or odd
                box[box_id] = even_odd(box_id, 1, param0)
                observed[box_id].second_even_odd = true
            elseif get_id(zone_id,'first_even_odd') == message_id then
                -- tells whether the first digit is even or odd
                box[box_id] = even_odd(box_id, 10, param0)
                observed[box_id].first_even_odd = true
            elseif get_id(zone_id,'range') == message_id then
                if observed[box_id].thief_tools_active then
                    -- Thief tools are the same as normal ranges but with larger bounds.
                    -- lower bound (param0) = solution - RANDINT(8,32)
                    -- upper bound (param1) = solution + RANDINT(8,32)
                    -- param0 + 33 > solution > param0 + 7
                    -- param1 - 7  > solution > param1 - 33
                    -- if the bound is less than 11 or greater than 98, the message changes to "greater" or "less" respectively
                    box[box_id] = greater_less(box_id, true, math.max(param1-33,param0+7) )
                    box[box_id] = greater_less(box_id, false, math.min(param0+33,param1-7) )
                    observed[box_id].thief_tools_active = false
                else
                    -- lower bound (param0) = solution - RANDINT(5,20)
                    -- upper bound (param1) = solution + RANDINT(5,20)
                    -- param0 + 21 > solution > param0 + 4
                    -- param1 - 4  > solution > param1 - 21
                    -- if the bound is less than 11 or greater than 98, the message changes to "greater" or "less" respectively
                    box[box_id] = greater_less(box_id, true, math.max(param1-21,param0+4) )
                    box[box_id] = greater_less(box_id, false, math.min(param0+21,param1-4) )
                    observed[box_id].range = true
                end
            elseif get_id(zone_id,'less') == message_id then
                -- Less is a range with 9 as the lower bound
                if observed[box_id].thief_tools_active then
                    box[box_id] = greater_less(box_id, true, math.max(9, param0-33) )
                    box[box_id] = greater_less(box_id, false, math.min(10+33,param0-7) )
                    observed[box_id].thief_tools_active = false
                else
                    box[box_id] = greater_less(box_id, true, math.max(9, param0-21) )
                    box[box_id] = greater_less(box_id, false, math.min(10+21,param0-4) )
                    observed[box_id].range = true
                end
            elseif get_id(zone_id,'greater') == message_id then
                -- Greater is a range with 100 as the upper bound
                if observed[box_id].thief_tools_active then
                    box[box_id] = greater_less(box_id, true, math.max(99-33,param0+7) )
                    box[box_id] = greater_less(box_id, false, math.min(100,param0+33) )
                    observed[box_id].thief_tools_active = false
                else
                    box[box_id] = greater_less(box_id, true, math.max(99-21,param0+4) )
                    box[box_id] = greater_less(box_id, false, math.min(100,param0+21) )
                    observed[box_id].range = true
                end
            elseif get_id(zone_id,'equal') == message_id then
                -- single number that is either the first or second digit of the solution
                local new = equal(box_id, true, param0)
                local duplicate = param0 * 10 + param0
                for k,v in pairs(new) do
                    if v == duplicate then
                        table.remove(new, k)
                    end
                end
                for _,v in pairs(equal(box_id, false, param0)) do table.insert(new, v) end
                table.sort(new)
                box[box_id] = new
                observed[box_id].equal = true
            elseif get_id(zone_id,'second_multiple') == message_id then
                -- three digit range including the second digit of the solution
                local new = equal(box_id, false, param0)
                for _,v in pairs(equal(box_id, false, param1)) do table.insert(new, v) end
                for _,v in pairs(equal(box_id, false, param2)) do table.insert(new, v) end
                table.sort(new)
                box[box_id] = new
                observed[box_id].second_multiple = true
            elseif get_id(zone_id,'first_multiple') == message_id then
                -- three digit range including the first digit of the solution
                local new = equal(box_id, true, param0)
                for _,v in pairs(equal(box_id, true, param1)) do table.insert(new, v) end
                for _,v in pairs(equal(box_id, true, param2)) do table.insert(new, v) end
                table.sort(new)
                box[box_id] = new
                observed[box_id].first_multiple = true
            elseif get_id(zone_id,'success') == message_id or get_id(zone_id,'failure') == message_id then
                box[box_id] = nil
            elseif get_id(zone_id,'tool_failure') == message_id then
                observed[box_id].thief_tools_active = false
            end
            active_box_id = box_id
            if last_chances then update_window(box_id, last_chances, last_recommendation) end
        elseif id == 0x34 then
            local box_id = original:unpack('I', 5)
            local mob = windower.ffxi.get_mob_by_id(box_id)
            if is_casket(mob) then
                local chances = original:byte(9)
                if box[box_id] == nil then
                    box[box_id] = table.copy(default)
                    observed[box_id] = table.copy(observed_default)
                end
                if chances > 0 and chances < 7 then
                    display(box_id, chances)
                end
            end
        elseif id == 0x5B then
            local removed_id = original:unpack('I', 17)
            box[removed_id] = nil
            observed[removed_id] = nil
            if active_box_id == removed_id then
                active_box_id = nil
                last_chances = nil
                update_window(nil, nil, nil)
            end
        end
    end
end

function watch_for_keys(id, original, modified, injected, blocked)
    if blocked then
    elseif (id == 0x036 or id == 0x037) and
        windower.ffxi.get_mob_by_id(modified:unpack('I',0x05)) and
        is_casket(windower.ffxi.get_mob_by_id(modified:unpack('I',0x05))) and
        (windower.ffxi.get_player().main_job == 'THF' or windower.ffxi.get_player().sub_job == 'THF') then
        
        local box_id = modified:unpack('I',0x05)
        if not box[box_id] then
            box[box_id] = table.copy(default)
            observed[box_id] = table.copy(observed_default)
        end
        
        if id == 0x037 and thief_tools[windower.ffxi.get_items(modified:byte(0x11))[modified:byte(0xF)].id] then
            observed[box_id].thief_tools_active = true
        elseif id == 0x036 then
            for i = 1,9 do
                if thief_tools[windower.ffxi.get_items(0)[modified:byte(0x30+i)].id] then
                    observed[box_id].thief_tools_active = true
                    break
                end
            end
        end
    end
end

-- Slash commands
windower.register_event('addon command', function(command, ...)
    command = (command or 'help'):lower()
    local args = {...}
    if command == 'help' or command == '?' then
        show_help()
    elseif command == 'show' then
        window_visible = true
        settings.ShowWindow = true
        pcall(config.save, settings)
        if window then pcall(function() window:show() end) end
        windower.add_to_chat(207, '[BoxDestroyer] Fenêtre affichée.')
    elseif command == 'hide' then
        window_visible = false
        settings.ShowWindow = false
        pcall(config.save, settings)
        if window then pcall(function() window:hide() end) end
        windower.add_to_chat(207, '[BoxDestroyer] Fenêtre masquée.')
    elseif command == 'toggle' then
        window_visible = not window_visible
        settings.ShowWindow = window_visible
        pcall(config.save, settings)
        update_window(active_box_id, last_chances, last_recommendation)
    elseif command == 'auto' or command == 'on' or command == 'off' then
        local mode = (command == 'auto') and tostring(args[1] or 'status'):lower() or command
        if mode == 'on' then
            auto_enabled = true
            auto_reset()
            windower.add_to_chat(207, '[BoxDestroyer Auto] Automatisation activée. Interagis UNE fois avec un coffre (Treasure Casket). Le menu ne s’ouvrira pas : c’est normal.')
        elseif mode == 'off' then
            auto_enabled = false
            auto_reset()
            windower.add_to_chat(207, '[BoxDestroyer Auto] Automatisation désactivée.')
        else
            windower.add_to_chat(207, ('[BoxDestroyer Auto] %s | phase: %s | essais: %d'):format(auto_enabled and 'activée' or 'désactivée', tostring(auto_phase or 'en attente'), auto_guesses))
        end
    elseif command == 'block' then
        auto_block = not auto_block
        windower.add_to_chat(207, '[BoxDestroyer Auto] Blocage du menu du coffre : ' .. (auto_block and 'activé (le menu ne s’ouvre plus)' or 'désactivé (le menu s’ouvre)'))
    elseif command == 'sniff' then
        sniff_start()
    elseif command == 'debug' then
        auto_debug = not auto_debug
        windower.add_to_chat(207, '[BoxDestroyer Auto] Debug : ' .. (auto_debug and 'activé' or 'désactivé'))
    elseif command == 'name' then
        local name = table.concat(args, ' ')
        if name == '' then
            windower.add_to_chat(207, '[BoxDestroyer] Usage : //bda name <nom exact du coffre>')
        else
            CASKET_NAMES[name] = true
            windower.add_to_chat(207, '[BoxDestroyer] Nom de coffre ajouté : ' .. name)
        end
    elseif command == 'status' then
        print_status()
    elseif command == 'list' or command == 'possibilities' then
        print_status()
    elseif command == 'reset' or command == 'clear' then
        if args[1] and tostring(args[1]):lower() == 'all' then reset_solver(nil, true) else reset_solver(active_box_id) end
    else
        windower.add_to_chat(207, '[BoxDestroyer] Commande inconnue. Utilise //bda help.')
    end
end)

-- register event callbacks

windower.register_event('incoming chunk', check_incoming_chunk)

windower.register_event('outgoing chunk', watch_for_keys)

windower.register_event('unload', function()
    if window then pcall(function() window:hide() end) end
end)


-- Experimental automatic mode.
-- Observé en jeu (client réel) : 0x034 (menu) -> OUT 0x05B (choix) -> IN 0x02A (message)
-- -> OUT 0x01A (le joueur ré-interagit) -> IN 0x034 avec une tentative en moins.

auto_reset = function()
    auto_box_id = nil
    auto_phase = nil
    auto_guesses = 0
    auto_hint_done = false
    auto_last_chances = nil
    auto_choice_sent = false
    auto_reopen_scheduled = false
    auto_msg_seen = false
    auto_token = auto_token + 1 -- invalide les watchdogs en cours
end

local function auto_stop(reason)
    if reason then
        windower.add_to_chat(207, '[BoxDestroyer Auto] ' .. reason)
    end
    auto_enabled = false
    auto_reset()
end

local function auto_arm_watchdog(box_id)
    auto_token = auto_token + 1
    local token = auto_token
    coroutine.schedule(function()
        if auto_enabled and auto_token == token and auto_box_id == box_id then
            if not auto_msg_seen then
                auto_stop('Le jeu n’a pas répondu au choix envoyé (aucun message 0x02A) : le paquet injecté semble refusé. Arrêt.')
            else
                auto_stop('Le jeu a répondu mais le menu suivant n’est pas revenu. Arrêt de sécurité.')
            end
        end
    end, 8)
end

-- Observé : le compteur de séquence du client avance d'environ 2,5 par seconde, même
-- à l'arrêt, mais le client n'envoie plus de paquets de position pendant un menu.
-- La dernière séquence vue est donc périmée : on l'estime avec le temps écoulé.
local last_out_seq = nil
local last_out_time = nil
local out_rate = 2.5
local last_inj_seq = nil
windower.register_event('outgoing chunk', function(id, original, modified, injected, blocked)
    if injected or type(original) ~= 'string' or #original < 4 then return end
    local seq = original:unpack('H', 3)
    if type(seq) ~= 'number' then return end
    local now = os.clock()
    if last_out_seq and last_out_time then
        local dt = now - last_out_time
        local ds = (seq - last_out_seq) % 0x10000
        if dt >= 1.0 and ds > 0 and ds < 1000 then
            local rate = ds / dt
            if rate >= 1.5 and rate <= 4 then out_rate = rate end
        end
    end
    last_out_seq, last_out_time = seq, now
end)

local function auto_set_sequence(packet)
    if type(last_out_seq) ~= 'number' or type(last_out_time) ~= 'number' then
        auto_stop('Aucun paquet client observé pour estimer la séquence. Arrêt de sécurité.')
        return false
    end
    local dt = os.clock() - last_out_time
    local seq = (last_out_seq + math.floor(dt * out_rate + 0.5) + 1) % 0x10000
    if last_inj_seq and seq == last_inj_seq then seq = (seq + 1) % 0x10000 end
    last_inj_seq = seq
    packet._sequence = seq
    if auto_debug then
        windower.add_to_chat(207, ('[BoxDestroyer Debug] séquence estimée %04X (dernier vu %04X il y a %.1f s, rythme %.2f/s)'):format(seq, last_out_seq, dt, out_rate))
    end
    return true
end

local function auto_send_choice(box_id, option_index, value, menu_data, chances)
    if not windower.ffxi.get_mob_by_id(box_id) or not menu_data then
        auto_stop('Coffre ou données du menu introuvables. Arrêt de sécurité.')
        return false
    end
    auto_choice_sent = false
    auto_reopen_scheduled = false
    auto_msg_seen = false
    auto_last_chances = chances
    coroutine.schedule(function()
        if not auto_enabled or auto_box_id ~= box_id then return end
        local packet = packets.new('outgoing', 0x05B, {
            ['Target'] = box_id,
            ['Option Index'] = option_index,
            ['_unknown1'] = value or 0,
            ['Target Index'] = menu_data.npc_index,
            ['Automated Message'] = false,
            ['_unknown2'] = 0,
            ['Zone'] = menu_data.zone,
            ['Menu ID'] = menu_data.menu_id,
        })
        if not auto_set_sequence(packet) then return end
        windower.add_to_chat(207, ('[BoxDestroyer Auto] Envoi du choix 0x%04X (valeur %s).'):format(option_index, tostring(value or 0)))
        packets.inject(packet)
        auto_choice_sent = true
    end, 0.6)
    return true
end

local function auto_reopen(box_id)
    local token = auto_token
    coroutine.schedule(function()
        if not auto_enabled or auto_box_id ~= box_id or auto_token ~= token then return end
        local mob = windower.ffxi.get_mob_by_id(box_id)
        if not is_casket(mob) then
            auto_stop('Le coffre n’est plus disponible. Arrêt.')
            return
        end
        local packet = packets.new('outgoing', 0x01A, {
            ['Target'] = box_id,
            ['Target Index'] = mob.index,
            ['Category'] = 0x00,
            ['Param'] = 0,
            ['_unknown1'] = 0,
            ['X Offset'] = 0,
            ['Z Offset'] = 0,
            ['Y Offset'] = 0,
        })
        if not auto_set_sequence(packet) then return end
        windower.add_to_chat(207, '[BoxDestroyer Auto] Réinteraction avec le coffre.')
        packets.inject(packet)
    end, 1.5)
end

local function auto_menu_data(original)
    return {
        npc_index = original:unpack('H', 41),
        zone = original:unpack('H', 43),
        menu_id = original:unpack('H', 45),
    }
end

local function auto_pick_guess(box_id, chances)
    local candidates = box[box_id]
    local guess = candidates[math.ceil(#candidates / 2)]
    if chances == 1 and observed[box_id] and observed[box_id].equal then
        for _,v in pairs(candidates) do
            if math.floor(v / 10) == v % 10 then guess = v break end
        end
    end
    return guess
end

-- Même logique que le conseil affiché par le solveur : indice ou combinaison ?
local function auto_decide(box_id, chances)
    local ok, clue_value, guess_value = pcall(calculate_odds, box_id, chances)
    if not ok then return 'guess' end
    local remaining = math.floor(#box[box_id] / math.pow(2, chances - 1))
    if remaining == 0 then remaining = 1 end
    if clue_value > guess_value and remaining ~= 1 and chances ~= 1 then
        return 'hint'
    end
    return 'guess'
end

local function auto_incoming_chunk(id, original, modified, injected, blocked)
    if not auto_enabled or blocked or type(original) ~= 'string' then
        return
    end

    if id == 0x34 then
        local box_id = original:unpack('I', 5)
        local mob = windower.ffxi.get_mob_by_id(box_id)
        if not is_casket(mob) then
            if not auto_box_id then
                windower.add_to_chat(207, ('[BoxDestroyer Auto] Menu ignoré : "%s" n’est pas un coffre connu. Si c’est bien un coffre, tape //bda name %s'):format(tostring(mob and mob.name or '?'), tostring(mob and mob.name or '<nom>')))
            end
            return
        end

        local chances = original:byte(9) or 0

        if not auto_box_id then
            auto_box_id = box_id
            auto_phase = 'ready'
            auto_guesses = 0
            windower.add_to_chat(207, ('[BoxDestroyer Auto] Coffre détecté (%s).'):format(tostring(box_id)))
        end
        if auto_box_id ~= box_id then return end

        if auto_phase == 'waiting' then
            if chances < 1 or chances > 6 then
                auto_stop('Menu final reçu : le coffre est terminé. Arrêt.')
                return
            end
            -- Le nouveau menu n'est valable que si notre choix est parti et a coûté une tentative.
            if auto_choice_sent and auto_last_chances and chances < auto_last_chances then
                auto_phase = 'ready'
            else
                return auto_block and true or nil -- menu en double ou trop tôt : on ignore
            end
        end
        if auto_phase ~= 'ready' then return end

        if chances < 1 or chances > 6 then
            auto_stop('Aucune tentative restante (ou menu final). Arrêt.')
            return
        end

        if box[box_id] == nil then box[box_id] = table.copy(default) end
        if observed[box_id] == nil then observed[box_id] = table.copy(observed_default) end
        local candidates = box[box_id]
        if #candidates == 0 then
            auto_stop('Aucune combinaison candidate. Arrêt sans envoyer de code.')
            return
        end

        local menu_data = auto_menu_data(original)
        local sent = false
        if auto_decide(box_id, chances) == 'hint' then
            windower.add_to_chat(207, ('[BoxDestroyer Auto] Indice (%d essais, %d candidats)...'):format(chances, #candidates))
            if auto_send_choice(box_id, 0x0102, 0, menu_data, chances) then
                auto_phase = 'waiting'
                auto_arm_watchdog(box_id)
                sent = true
            end
        else
            if auto_guesses >= AUTO_MAX_GUESSES then
                auto_stop('Limite de sécurité de 6 combinaisons atteinte.')
                return
            end
            local guess = auto_pick_guess(box_id, chances)
            windower.add_to_chat(207, ('[BoxDestroyer Auto] Combinaison %d/%d : %02d (%d candidats)'):format(auto_guesses + 1, AUTO_MAX_GUESSES, guess, #candidates))
            if auto_send_choice(box_id, 0x0101, guess, menu_data, chances) then
                auto_guesses = auto_guesses + 1
                auto_phase = 'waiting'
                auto_arm_watchdog(box_id)
                sent = true
            end
        end
        -- Le client ne doit pas ouvrir son menu : un menu ouvert empêche l'envoi de prendre effet.
        if sent and auto_block then return true end

    elseif id == 0x2A and auto_box_id then
        local box_id = original:unpack('I', 5)
        if box_id ~= auto_box_id then return end
        local message_id = original:unpack('H', 27) % 0x8000
        if get_id(zone_id, 'success') == message_id then
            auto_stop('Coffre ouvert !')
        elseif get_id(zone_id, 'failure') == message_id then
            auto_stop('Le jeu a signalé un échec. Arrêt de sécurité.')
        else
            auto_msg_seen = true
            if auto_phase == 'waiting' and auto_choice_sent and not auto_reopen_scheduled then
                auto_reopen_scheduled = true
                auto_reopen(box_id)
            end
        end
    end
end

sniff_start = function()
    sniff_phase = 1
    sniff_base = {}
    sniff_new = {}
    windower.add_to_chat(207, '[BoxDestroyer Sniff] Phase 1 (5 s) : ne touche à rien.')
    coroutine.schedule(function()
        sniff_phase = 2
        windower.add_to_chat(207, '[BoxDestroyer Sniff] Phase 2 (8 s) : clique le coffre MAINTENANT et choisis une option.')
        coroutine.schedule(function()
            sniff_phase = nil
            local list = {}
            for pid, count in pairs(sniff_new) do list[#list + 1] = ('0x%03X x%d'):format(pid, count) end
            table.sort(list)
            windower.add_to_chat(207, '[BoxDestroyer Sniff] Paquets apparus pendant le clic : ' .. (#list > 0 and table.concat(list, ', ') or 'aucun'))
        end, 8)
    end, 5)
end

local function hex_dump(data, n)
    local t = {}
    for i = 1, math.min(#data, n or 32) do t[#t + 1] = ('%02X'):format(data:byte(i)) end
    return table.concat(t, ' ')
end

-- Compare tes choix manuels (client) avec ceux de l'addon (INJECTE) : //bda debug
windower.register_event('outgoing chunk', function(id, original, modified, injected, blocked)
    if auto_debug and type(original) == 'string' and id ~= 0x015 then
        local detail = (id == 0x05B or id == 0x01A) and hex_dump(original, 24) or ('seq ' .. hex_dump(original:sub(3, 4), 2))
        windower.add_to_chat(207, ('[BoxDestroyer Debug] t=%.1f OUT 0x%03X %s : %s'):format(os.clock() % 1000, id, injected and 'INJECTE' or 'client', detail))
    end
end)

local function debug_incoming_chunk(id, original, modified, injected, blocked)
    if sniff_phase == 1 then
        sniff_base[id] = true
    elseif sniff_phase == 2 and not sniff_base[id] then
        sniff_new[id] = (sniff_new[id] or 0) + 1
    end
    if not auto_debug or type(original) ~= 'string' then return end
    if id == 0x34 then
        local box_id = original:unpack('I', 5)
        local mob = windower.ffxi.get_mob_by_id(box_id)
        windower.add_to_chat(207, ('[BoxDestroyer Debug] 0x034 cible="%s" id=%s chances=%s | auto=%s phase=%s'):format(
            tostring(mob and mob.name or '?'), tostring(box_id), tostring(original:byte(9)), tostring(auto_enabled), tostring(auto_phase)))
        windower.add_to_chat(207, '[BoxDestroyer Debug] IN 0x034 : ' .. hex_dump(original, 48))
    elseif id == 0x2A or id == 0x52 or id == 0x5B or id == 0x09 or id == 0x27 then
        if auto_box_id or id == 0x2A then
            windower.add_to_chat(207, ('[BoxDestroyer Debug] paquet 0x%03X | phase=%s | hint=%s'):format(id, tostring(auto_phase), tostring(auto_hint_done)))
        end
    end
end
windower.register_event('incoming chunk', debug_incoming_chunk)

windower.register_event('incoming chunk', auto_incoming_chunk)

windower.add_to_chat(207, '[BoxDestroyer Auto] Addon chargé. Tape //bda help')
