/* SMBstack interface texts
   FILE: web/i18n.js */
(function () {
    // Spanish when the browser's main language is Spanish, English otherwise
    var browserLang = (navigator.languages && navigator.languages[0]) || navigator.language || 'en';
    var isSpanish = /^es\b/i.test(browserLang);

    // key: [English, Spanish]
    var texts = {
        // main page
        headerTitle: ['Shared Folder & Audit', 'Carpeta compartida y auditoría'],
        toggleTheme: ['Toggle dark/light mode', 'Cambiar modo oscuro/claro'],
        tabShared: ['Shared', 'Compartido'],
        tabAudit: ['Audit', 'Auditoría'],
        tabReport: ['Report', 'Informe'],

        // shared folder
        titleShared: ['SMBstack — Shared Folder', 'SMBstack — Carpeta compartida'],
        sharedFolder: ['Shared Folder', 'Carpeta compartida'],
        notConfigured: ['Shared folder not configured. Check /etc/smbstack/smbstack.env',
            'Carpeta compartida sin configurar. Revise /etc/smbstack/smbstack.env'],
        cannotReadDir: ['Unable to read directory.', 'No se puede leer la carpeta.'],
        msgUploaded: ['File uploaded successfully.', 'Archivo subido correctamente.'],
        msgUploadComplete: ['Upload complete.', 'Subida completada.'],
        msgTreePartial: ['Some items could not be uploaded or already exist.',
            'Algunos elementos no se pudieron subir o ya existen.'],
        msgTreeError: ['Folder upload failed. Check folder names, permissions and file sizes.',
            'No se pudo subir la carpeta. Revise nombres, permisos y tamaños.'],
        msgTreeLimit: ['The upload was incomplete. Check the server file count and size limits.',
            'La subida quedó incompleta. Revise los límites de cantidad y tamaño del servidor.'],
        msgPartial: ['Some files were uploaded, but others failed.',
            'Algunos archivos se subieron, pero otros fallaron.'],
        msgRecycled: ['Item moved to recycle bin.', 'Elemento movido a la papelera.'],
        msgProtected: ['Root folders cannot be deleted.', 'Las carpetas raíz no se pueden eliminar.'],
        msgRootLocked: ['Not allowed in root: open a folder first.',
            'No se permite en la raíz: abra primero una carpeta.'],
        msgFolderCreated: ['Folder created successfully.', 'Carpeta creada correctamente.'],
        msgFolderFailed: ['Could not create folder. Check permissions.',
            'No se pudo crear la carpeta. Revise los permisos.'],
        msgFileCreated: ['File created successfully.', 'Archivo creado correctamente.'],
        msgFileFailed: ['Could not create file. Check permissions.',
            'No se pudo crear el archivo. Revise los permisos.'],
        msgFolderExists: ['Folder not created: name already in use.',
            'Carpeta no creada: el nombre ya está en uso.'],
        msgFileExists: ['File not created: name already in use.',
            'Archivo no creado: el nombre ya está en uso.'],
        msgUploadExists: ['Upload skipped: a file with that name already exists.',
            'Subida omitida: ya existe un archivo con ese nombre.'],
        msgCsrf: ['Security check failed (page may be stale). Please reload the page and try again.',
            'Falló la comprobación de seguridad. Recargue la página e intente de nuevo.'],
        msgError: ['Operation failed. Check permissions.', 'La operación falló. Revise los permisos.'],
        folders: ['{n} folders', '{n} carpetas'],
        folders_one: ['{n} folder', '{n} carpeta'],
        files: ['{n} files', '{n} archivos'],
        files_one: ['{n} file', '{n} archivo'],
        reload: ['Reload', 'Recargar'],
        upload: ['Upload', 'Subir'],
        newFolder: ['New Folder', 'Nueva carpeta'],
        newFile: ['New File', 'Nuevo archivo'],
        downloadSelected: ['Download Selected', 'Descargar selección'],
        selectFilesOrFolder: ['Select Files or Folder', 'Elegir archivos o carpeta'],
        send: ['Send', 'Enviar'],
        cancel: ['Cancel', 'Cancelar'],
        create: ['Create', 'Crear'],
        dropHint: ['or drag & drop files and folders here', 'o arrastre archivos y carpetas aquí'],
        folderName: ['Folder name', 'Nombre de la carpeta'],
        fileName: ['File name (e.g. notes.txt)', 'Nombre del archivo (ej. notas.txt)'],
        optionalContent: ['Optional content...', 'Contenido opcional...'],
        name: ['Name', 'Nombre'],
        size: ['Size', 'Tamaño'],
        modified: ['Modified', 'Modificado'],
        actions: ['Actions', 'Acciones'],
        parentFolder: ['.. (parent folder)', '.. (carpeta superior)'],
        open: ['Open', 'Abrir'],
        preview: ['Preview', 'Vista previa'],
        view: ['View', 'Ver'],
        download: ['Download', 'Descargar'],
        emptyFolder: ['Empty folder', 'Carpeta vacía'],
        selectFile: ['Select {name} for download', 'Seleccionar {name} para descargar'],
        confirmFolder: ['Move this folder to recycle bin?', '¿Mover esta carpeta a la papelera?'],
        confirmFile: ['Move this file to recycle bin?', '¿Mover este archivo a la papelera?'],
        filesSelected: ['{n} files selected', '{n} archivos seleccionados'],
        treeSelected: ['{folders} folders, {n} files selected', '{folders} carpetas, {n} archivos seleccionados'],
        dropFailed: ['Could not read the dropped folder. Select it again and retry.',
            'No se pudo leer la carpeta arrastrada. Selecciónela de nuevo.'],
        uploading: ['Uploading...', 'Subiendo...'],
        uploadRejected: ['Upload rejected. Check the server upload size and file count limits.',
            'Subida rechazada. Revise los límites de tamaño y cantidad del servidor.'],
        uploadHttp: ['Upload failed (HTTP {status}).', 'La subida falló (HTTP {status}).'],
        uploadNetwork: ['Upload failed. Please check your connection and try again.',
            'La subida falló. Revise su conexión e intente de nuevo.'],

        // audit viewer
        titleAudit: ['SMBstack — Audit Viewer', 'SMBstack — Visor de auditoría'],
        auditHeading: ['SMBstack — Audit Viewer', 'SMBstack — Visor de auditoría'],
        auditSubtitle: ['Real-time Audit Log Monitoring', 'Registro de auditoría en tiempo real'],
        totalRecords: ['Total Records:', 'Total de registros:'],
        search: ['🔍 Search...', '🔍 Buscar...'],
        hideAdvanced: ['⚙️ Hide Advanced Filters', '⚙️ Ocultar filtros avanzados'],
        showAdvanced: ['⚙️ Advanced Filters', '⚙️ Filtros avanzados'],
        clearFilters: ['Clear All Filters', 'Limpiar filtros'],
        exportPdf: ['Export PDF', 'Exportar PDF'],
        autoRefresh: ['🔄 Auto Refresh', '🔄 Recarga automática'],
        autoRefreshOn: ['🔄 Auto Refresh ON', '🔄 Recarga automática: SÍ'],
        autoRefreshOff: ['🔄 Auto Refresh OFF', '🔄 Recarga automática: NO'],
        off: ['Off', 'No'],
        dateFrom: ['📅 Date From', '📅 Desde'],
        dateTo: ['📅 Date To', '📅 Hasta'],
        ipAddress: ['🌐 IP Address', '🌐 Dirección IP'],
        filterByIp: ['Filter by IP', 'Filtrar por IP'],
        action: ['⚡ Action', '⚡ Acción'],
        allActions: ['All actions', 'Todas las acciones'],
        thTimestamp: ['Timestamp', 'Fecha y hora'],
        thShare: ['Share', 'Recurso'],
        thAction: ['Action', 'Acción'],
        thFile: ['File', 'Archivo'],
        loadingRecords: ['Loading records...', 'Cargando registros...'],
        loadFailed: ['Failed to load logs', 'No se pudieron cargar los registros'],
        serverError: ['Internal server error', 'Error interno del servidor'],
        noRecords: ['No records found', 'No hay registros'],
        showing: ['Showing {from}-{to} of {total} records', 'Mostrando {from}-{to} de {total} registros'],
        showingNone: ['Showing 0 of 0 records', 'Mostrando 0 de 0 registros'],
        show: ['Show:', 'Mostrar:'],
        nothingToExport: ['No records to export', 'No hay registros para exportar'],
        nothingToday: ['No records found for today', 'No hay registros de hoy'],
        reportFiltered: ['Samba Audit Report - Filtered Results', 'Informe de auditoría de Samba - Resultados filtrados'],
        reportToday: ['Samba Audit Report - Today ({date})', 'Informe de auditoría de Samba - Hoy ({date})'],
        exportLimited: ['⚠️ Export limited to first {n} records to prevent browser crash.',
            '⚠️ Exportación limitada a los primeros {n} registros para no bloquear el navegador.'],
        noteFiltered: ['Filtered results based on your search criteria.', 'Resultados según los filtros aplicados.'],
        noteToday: ['Records from today only.', 'Solo registros de hoy.'],
        generatedLabel: ['Generated:', 'Generado:'],
        printBlocked: ['Unable to open print window. Check your browser settings.',
            'No se puede abrir la ventana de impresión. Revise la configuración del navegador.'],

        // disk report
        titleReport: ['SMBstack — Disk Report', 'SMBstack — Informe de disco'],
        loadingReport: ['Loading report...', 'Cargando informe...'],
        topExtensions: ['Top extensions by size', 'Extensiones que más ocupan'],
        topFolders: ['Top folders by size', 'Carpetas que más ocupan'],
        largestFiles: ['Largest files', 'Archivos más grandes'],
        extension: ['Extension', 'Extensión'],
        filesHeading: ['Files', 'Archivos'],
        avgSize: ['Avg. size', 'Tamaño medio'],
        totalSize: ['Total size', 'Tamaño total'],
        percent: ['Share', 'Porcentaje'],
        folder: ['Folder', 'Carpeta'],
        file: ['File', 'Archivo'],
        generated: ['Generated', 'Generado'],
        noReport: ['No report yet. It is built daily at 03:00 by smbreport.sh',
            'Todavía no hay informe. smbreport.sh lo genera cada día a las 03:00'],
        reportError: ['Error loading report.', 'Error al cargar el informe.']
    };

    // Text for a key, with {name} placeholders taken from values
    window.t = function (key, values) {
        values = values || {};
        if (Number(values.n) === 1 && texts[key + '_one']) key += '_one';
        return texts[key][isSpanish ? 1 : 0].replace(/\{(\w+)\}/g, function (match, name) {
            return name in values ? values[name] : match;
        });
    };

    window.uiLocale = isSpanish ? browserLang : 'en-US';
    document.documentElement.lang = isSpanish ? 'es' : 'en';

    // Translate the markup; data-* attributes of each element fill the placeholders
    function translatePage() {
        var targets = {
            'data-i18n': 'textContent',
            'data-i18n-title': 'title',
            'data-i18n-placeholder': 'placeholder',
            'data-i18n-aria': 'ariaLabel'
        };
        Object.keys(targets).forEach(function (attribute) {
            document.querySelectorAll('[' + attribute + ']').forEach(function (element) {
                element[targets[attribute]] = window.t(element.getAttribute(attribute), element.dataset);
            });
        });
    }

    if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', translatePage);
    } else {
        translatePage();
    }
})();
