/* Which environment variables a program and those it starts get (Wine patch 0021).
 *
 * This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
 *
 * Usage: schnitzel-environment.exe LOG NAME,NAME... [PROGRAM...]
 * Adds a line with its file name, "64" or "32" and the variables to LOG, starts the first PROGRAM with
 * the rest of the list and waits for it. "+" between programs: the ones after it are started by this
 * program too, one after the other.
 *
 * That is the Windows environment. The Unix one, which Metal and Rosetta read, is separate: if UNIX_LOG is
 * set (a Unix path without spaces), macOS's own env adds it there, started by this program. */
#include <windows.h>
#include <stdio.h>
#include <string.h>

int main( int argc, char **argv )
{
    char path[MAX_PATH], value[256], line[2048], names[512], command[2048], *name, *file;
    STARTUPINFOA startup = { sizeof(startup) };
    PROCESS_INFORMATION process;
    DWORD code;
    FILE *log;
    int i;

    if (argc < 3) return 2;
    GetModuleFileNameA( NULL, path, sizeof(path) );
    file = strrchr( path, '\\' );
    sprintf( line, "%s %d", file ? file + 1 : path, (int)sizeof(void *) * 8 );
    strcpy( names, argv[2] );
    for (name = strtok( names, "," ); name; name = strtok( NULL, "," ))
    {
        if (!GetEnvironmentVariableA( name, value, sizeof(value) )) strcpy( value, "-" );
        sprintf( line + strlen(line), " %s=%s", name, value );
    }
    if (!(log = fopen( argv[1], "a" ))) return 3;
    fprintf( log, "%s\n", line );
    fclose( log );
    if (GetEnvironmentVariableA( "UNIX_LOG", value, sizeof(value) ))
    {
        sprintf( command, "Z:\\bin\\sh -c \"(echo == %s; env) >> %s\"", file ? file + 1 : path, value );
        if (!CreateProcessA( NULL, command, NULL, NULL, FALSE, 0, NULL, NULL, &startup, &process )) return 5;
        Sleep( 700 );  /* a Unix program can't be waited for */
    }

    for (i = 3; i < argc; i++)
    {
        sprintf( command, "\"%s\" \"%s\" \"%s\"", argv[i], argv[1], argv[2] );
        while (i + 1 < argc && strcmp( argv[i + 1], "+" )) sprintf( command + strlen(command), " \"%s\"", argv[++i] );
        i++;  /* the "+" */
        if (!CreateProcessA( NULL, command, NULL, NULL, FALSE, 0, NULL, NULL, &startup, &process )) return 4;
        WaitForSingleObject( process.hProcess, INFINITE );
        GetExitCodeProcess( process.hProcess, &code );
        CloseHandle( process.hThread );
        CloseHandle( process.hProcess );
        if (code) return code;
    }
    return 0;
}
