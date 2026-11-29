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
_addon.version = '0.1.5-debug'
_addon.commands = {'bda', 'boxdestroyer', 'boxdestroyer_auto'}
_addon.author = 'Seth VanHeulen (Acacia@Odin)'

windower.add_to_chat(207, '[BoxDestroyer] Version 0.1.5-debug chargée.')

-- modules

require('pack')
require('tables')
require('chat')
local packets = require('packets')

-- Automation is opt-in. Enable with //bda auto on (or //boxdestroyer auto on).
local auto_enabled = false
local auto_box_id = nil
local auto_phase = nil
local auto_guesses = 0
local auto_max_attempts = nil
local auto_waiting_release = false
local auto_next_menu = nil
local auto_scan_for_casket
local AUTO_DEFAULT_MAX_ATTEMPTS = 6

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
        lines[#lines + 1] = '//boxdestroyer list pour tout afficher'
    else
        lines[#lines + 1] = 'En attente d’un coffre marron...'
        lines[#lines + 1] = '//boxdestroyer help pour les commandes'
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
    windower.add_to_chat(207, '[BoxDestroyer] Commandes : //bda help | show | hide | toggle | status | list | reset | scan')
    windower.add_to_chat(207, '[BoxDestroyer] Alias aussi disponibles : //boxdestroyer et //boxdestroyer_auto.')
    windower.add_to_chat(207, '[BoxDestroyer] //bda reset all : réinitialise tous les coffres suivis.')
    windower.add_to_chat(207, '[BoxDestroyer] Le solveur recommande les essais ; il ne saisit jamais de combinaison à ta place.')
end

-- display helper function

function display(id, chances)
    if not box[id] or #box[id] == 0 then
        windower.add_to_chat(207, '[BoxDestroyer] Aucun candidat restant : vérifie les indices ou réinitialise avec //boxdestroyer reset.')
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

-- Treasure Casket names can be exposed with or without a space by the entity API.
local function is_treasure_casket(mob)
    if not mob or type(mob.name) ~= 'string' then return false end
    local normalized = mob.name:lower():gsub('[^%a]', '')
    return normalized:find('treasurecasket', 1, true) ~= nil
        or normalized:find('casket', 1, true) ~= nil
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
            if is_treasure_casket(mob) then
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
        is_treasure_casket(windower.ffxi.get_mob_by_id(modified:unpack('I',0x05))) and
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
    elseif command == 'scan' then
        local player = windower.ffxi.get_player()
        local mobs = windower.ffxi.get_mob_array()
        local found = 0
        windower.add_to_chat(207, '[BoxDestroyer Auto] Diagnostic de détection :')
        if player and mobs then
            for _, mob in pairs(mobs) do
                if mob and mob.name and mob.x and mob.y and player.x and player.y then
                    local dx, dy = mob.x - player.x, mob.y - player.y
                    local distance = math.sqrt(dx * dx + dy * dy)
                    if distance <= 50 then
                        found = found + 1
                        windower.add_to_chat(207, ('[BoxDestroyer Auto] %s | ID %s | index %s | %.1f yalms%s'):format(
                            tostring(mob.name), tostring(mob.id), tostring(mob.index), distance,
                            is_treasure_casket(mob) and ' | NOM COFFRE RECONNU' or ''))
                    end
                end
            end
        end
        windower.add_to_chat(207, ('[BoxDestroyer Auto] %d entité(s) dans les 50 yalms.'):format(found))
    elseif command == 'auto' then
        local mode = tostring(args[1] or 'status'):lower()
        if mode == 'on' then
            auto_enabled = true
            auto_box_id = nil
            auto_phase = nil
            auto_guesses = 0
            auto_max_attempts = nil
            auto_waiting_release = false
            auto_next_menu = nil
            windower.add_to_chat(207, '[BoxDestroyer Auto] Automatisation activée. Recherche automatique d’un coffre marron à portée...')
            coroutine.schedule(auto_scan_for_casket, 0.2)
        elseif mode == 'off' then
            auto_enabled = false
            auto_box_id = nil
            auto_phase = nil
            auto_guesses = 0
            auto_max_attempts = nil
            auto_waiting_release = false
            auto_next_menu = nil
            windower.add_to_chat(207, '[BoxDestroyer Auto] Automatisation désactivée.')
        else
            windower.add_to_chat(207, ('[BoxDestroyer Auto] %s | phase: %s | essais: %d'):format(auto_enabled and 'activée' or 'désactivée', tostring(auto_phase or 'en attente'), auto_guesses))
        end
    elseif command == 'status' then
        print_status()
    elseif command == 'list' or command == 'possibilities' then
        print_status()
    elseif command == 'reset' or command == 'clear' then
        if args[1] and tostring(args[1]):lower() == 'all' then reset_solver(nil, true) else reset_solver(active_box_id) end
    else
        local received = tostring(command)
        for i, value in ipairs(args) do
            received = received .. ' | arg' .. i .. '=' .. tostring(value)
        end
        windower.add_to_chat(207, '[BoxDestroyer DEBUG] commande reçue : ' .. received)
        windower.add_to_chat(207, '[BoxDestroyer] Commande inconnue. Utilise help.')
    end
end)

-- register event callbacks

windower.register_event('incoming chunk', check_incoming_chunk)

windower.register_event('outgoing chunk', watch_for_keys)

windower.register_event('unload', function()
    if window then pcall(function() window:hide() end) end
end)


-- Experimental automatic mode.
-- Uses Windower's documented packet constructors. It remains disabled until
-- explicitly enabled, and stops on success, failure, missing candidates or
-- after six submitted combinations.
local function auto_stop(reason)
    if reason then
        windower.add_to_chat(207, '[BoxDestroyer Auto] ' .. reason)
    end
    auto_enabled = false
    auto_box_id = nil
    auto_phase = nil
    auto_guesses = 0
    auto_max_attempts = nil
    auto_waiting_release = false
    auto_next_menu = nil
end

local function auto_send_choice(box_id, option_index, value, menu_data)
    local mob = windower.ffxi.get_mob_by_id(box_id)
    if not mob or not menu_data then
        auto_stop('Impossible de retrouver le coffre ou son menu. Arrêt de sécurité.')
        return false
    end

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
    packets.inject(packet)
    return true
end

local function auto_reopen(box_id)
    coroutine.schedule(function()
        if not auto_enabled or auto_box_id ~= box_id or auto_phase ~= 'reopen' then
            return
        end
        local mob = windower.ffxi.get_mob_by_id(box_id)
        if not is_treasure_casket(mob) then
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
        auto_phase = auto_next_menu or 'guess_menu'
        auto_next_menu = nil
        packets.inject(packet)
    end, 0.8)
end

-- Repère automatiquement un coffre marron visible à portée.
auto_scan_for_casket = function()
    if not auto_enabled or auto_box_id then return end

    local player = windower.ffxi.get_player()
    local mobs = windower.ffxi.get_mob_array()
    if player and mobs and player.x and player.y then
        local nearest, nearest_distance = nil, 5.5
        for _, mob in pairs(mobs) do
            if is_treasure_casket(mob) and mob.id and mob.index
                and mob.index > 0 and mob.x and mob.y then
                local dx, dy = mob.x - player.x, mob.y - player.y
                local distance = math.sqrt(dx * dx + dy * dy)
                if distance <= nearest_distance then
                    nearest, nearest_distance = mob, distance
                end
            end
        end

        if nearest then
            auto_box_id = nearest.id
            auto_phase = 'initial_wait_menu'
            auto_guesses = 0
            auto_waiting_release = false
            windower.add_to_chat(207, ('[BoxDestroyer Auto] Coffre détecté à %.1f yalms. Clic initial injecté.'):format(nearest_distance))
            local packet = packets.new('outgoing', 0x01A, {
                ['Target'] = nearest.id,
                ['Target Index'] = nearest.index,
                ['Category'] = 0x00,
                ['Param'] = 0,
                ['_unknown1'] = 0,
                ['X Offset'] = 0,
                ['Z Offset'] = 0,
                ['Y Offset'] = 0,
            })
            packets.inject(packet)
        end
    end

    if auto_enabled and not auto_box_id then
        coroutine.schedule(auto_scan_for_casket, 0.5)
    end
end

local function auto_send_attempt(box_id, menu_data)
    if not auto_send_choice(box_id, 0x0000, 0x4000, menu_data) then return false end

    -- Ne pas injecter de 0x016 ici : c'est une demande de mise à jour
    -- d'entité, pas une fermeture de dialogue. Le 0x052 serveur pilote la suite.
    return true
end

local function auto_incoming_chunk(id, original, modified, injected, blocked)
    if not auto_enabled or blocked or type(original) ~= 'string' then
        return
    end

    if id == 0x34 then
        local box_id = original:unpack('I', 5)
        local mob = windower.ffxi.get_mob_by_id(box_id)
        if not is_treasure_casket(mob) then
            return
        end

        local menu_data = {
            npc_index = original:unpack('H', 41),
            zone = original:unpack('H', 43),
            menu_id = original:unpack('H', 45),
        }

        if not auto_box_id then
            auto_box_id = box_id
            auto_phase = 'attempt_menu'
            auto_guesses = 0
        end
        if auto_box_id ~= box_id then return end
        if auto_phase == 'initial_wait_menu' then
            auto_phase = 'attempt_menu'
        end

        if auto_phase == 'attempt_menu' then
            windower.add_to_chat(207, '[BoxDestroyer Auto] Envoi de Attempt to unlock it...')
            if auto_send_attempt(box_id, menu_data) then
                auto_phase = 'waiting_attempt_release'
            end
        elseif auto_phase == 'hint_menu' then
            local chances = original:byte(9) or 0
            if not auto_max_attempts and (chances == 5 or chances == 6) then
                auto_max_attempts = chances
                windower.add_to_chat(207, ('[BoxDestroyer Auto] %d tentatives détectées pour ce coffre.'):format(auto_max_attempts))
            end
            auto_max_attempts = auto_max_attempts or AUTO_DEFAULT_MAX_ATTEMPTS
            if auto_guesses >= auto_max_attempts then
                auto_stop(('Limite de %d tentatives atteinte.'):format(auto_max_attempts))
                return
            end
            windower.add_to_chat(207, ('[BoxDestroyer Auto] Demande de l’indice (essai %d/%d)...'):format(auto_guesses + 1, auto_max_attempts))
            if auto_send_choice(box_id, 0x0102, 0, menu_data) then
                auto_guesses = auto_guesses + 1
                auto_phase = 'waiting_hint'
            end
        elseif auto_phase == 'guess_menu' then
            local chances = original:byte(9) or 0
            local candidates = box[box_id]
            if not auto_max_attempts and (chances == 5 or chances == 6) then
                auto_max_attempts = chances
                windower.add_to_chat(207, ('[BoxDestroyer Auto] %d tentatives détectées pour ce coffre.'):format(auto_max_attempts))
            end
            auto_max_attempts = auto_max_attempts or AUTO_DEFAULT_MAX_ATTEMPTS
            if chances == 0 or auto_guesses >= auto_max_attempts then
                auto_stop(('Plus d’essais disponibles ou limite de %d tentatives atteinte (indices compris).'):format(auto_max_attempts))
                return
            end
            if not candidates or #candidates == 0 then
                auto_stop('Aucune combinaison candidate. Arrêt sans envoyer de code.')
                return
            end
            local guess = candidates[math.ceil(#candidates / 2)]
            windower.add_to_chat(207, ('[BoxDestroyer Auto] Essai %d/%d : code %02d'):format(auto_guesses + 1, auto_max_attempts, guess))
            if auto_send_choice(box_id, 0x0101, guess, menu_data) then
                auto_guesses = auto_guesses + 1
                auto_phase = 'waiting_guess'
            end
        end

    elseif id == 0x2A and auto_box_id then
        local box_id = original:unpack('I', 5)
        if box_id ~= auto_box_id then
            return
        end
        local message_id = original:unpack('H', 27) % 0x8000
        if get_id(zone_id, 'success') == message_id then
            auto_stop('Coffre ouvert !')
            return
        elseif get_id(zone_id, 'failure') == message_id then
            auto_stop('Le coffre a signalé un échec. Arrêt.')
            return
        end

        -- La réponse de l'indice/de la combinaison arrive avant la fermeture
        -- complète du dialogue. Attendre le paquet NPC Release (0x052) évite
        -- d'envoyer l'interaction suivante pendant que le menu est encore actif.
        if auto_phase == 'waiting_hint' or auto_phase == 'waiting_guess' then
            auto_phase = 'waiting_release'
            auto_waiting_release = true
            windower.add_to_chat(207, '[BoxDestroyer Auto] Réponse reçue, attente de la fermeture du dialogue...')
        end

    elseif id == 0x052 and auto_box_id then
        local box_id = auto_box_id
        if auto_phase == 'waiting_attempt_release' then
            auto_next_menu = 'hint_menu'
            auto_phase = 'reopen'
            windower.add_to_chat(207, '[BoxDestroyer Auto] Attempt validé, réouverture pour demander le premier indice...')
            auto_reopen(box_id)
        elseif auto_phase == 'waiting_release' and auto_waiting_release then
            auto_waiting_release = false
            auto_next_menu = 'guess_menu'
            auto_phase = 'reopen'
            windower.add_to_chat(207, '[BoxDestroyer Auto] Dialogue fermé, réouverture automatique du coffre...')
            auto_reopen(box_id)
        end
    end
end

windower.register_event('incoming chunk', auto_incoming_chunk)
