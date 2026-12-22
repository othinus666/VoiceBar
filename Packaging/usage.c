// Kernel resource counters only. No debugger or process memory access.
#include <libproc.h>
#include <sys/resource.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
int main(int argc, char **argv) {
    if (argc != 2) return 1;
    int pid = atoi(argv[1]);
    char path[PROC_PIDPATHINFO_MAXSIZE];
    if (pid <= 0 || proc_pidpath(pid,path,sizeof(path)) <= 0 ||
        strcmp(path,"/Applications/VoiceBar.app/Contents/MacOS/VoiceBar")) return 2;
    struct rusage_info_v4 info;
    if (proc_pid_rusage(pid,RUSAGE_INFO_V4,(rusage_info_t *)&info)) {
        perror("proc_pid_rusage");
        return 3;
    }
    printf("PID %d resident %.2f MiB footprint %.2f MiB peak footprint %.2f MiB disk read %llu B written %llu B\n",
           pid, info.ri_resident_size/1048576., info.ri_phys_footprint/1048576.,
           info.ri_lifetime_max_phys_footprint/1048576.,info.ri_diskio_bytesread,info.ri_diskio_byteswritten);
    return 0;
}
