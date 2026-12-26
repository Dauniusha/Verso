-- Only called by NotesBridge.swift after the user selects --sync or --watch.
-- Never identify an existing note solely by its display name.
on run argv
    set noteTitle to item 1 of argv
    set htmlFile to POSIX file (item 2 of argv)
    set expectedID to item 3 of argv
    set expectedVersion to item 4 of argv
    set folderNames to items 5 thru -1 of argv
    set newBody to read htmlFile as «class utf8»
    tell application "Notes"
        set parentFolder to default account
        repeat with part in folderNames
            set folderTitle to contents of part
            set foundFolders to (every folder of parentFolder whose name is folderTitle)
            if (count of foundFolders) > 1 then error "Найдено несколько одноимённых папок."
            if (count of foundFolders) = 0 then
                if expectedID is not "" then error "Исходная папка перемещена или переименована."
                set parentFolder to make new folder at parentFolder with properties {name:folderTitle}
            else
                set parentFolder to item 1 of foundFolders
            end if
            if (class of parentFolder is folder) and (shared of parentFolder) then error "Выберите личную папку."
        end repeat
        set foundNotes to (every note of parentFolder whose name is noteTitle)
        if expectedID is "" then
            if (count of foundNotes) > 0 then error "Одноимённая заметка уже существует. Выберите другой путь."
            set targetNote to make new note at parentFolder with properties {body:newBody}
        else
            if (count of foundNotes) is not 1 then error "Исходная заметка удалена, переименована или неоднозначна."
            set targetNote to item 1 of foundNotes
            if (id of targetNote) is not expectedID then error "Заметка с таким заголовком принадлежит другому источнику."
            if (password protected of targetNote) or (shared of targetNote) or ((count of attachments of targetNote) > 0) then error "У заметки есть вложения, блокировка или общий доступ."
            if ((modification date of targetNote) as text) is not expectedVersion then error "Заметка изменена на Mac. Запись пропущена."
            set body of targetNote to newBody
        end if
        return (id of targetNote) & linefeed & ((modification date of targetNote) as text)
    end tell
end run
