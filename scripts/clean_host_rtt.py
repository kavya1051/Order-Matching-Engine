with open('host/me_test_suite.c', 'r', encoding='utf-8') as f:
    content = f.read()

# 1. Remove host latency lines in summary report
target1 = '''        if (min_host_ms < 1e8) {
            printf("  Host Execution Latency (Min)  : %.2f ms\\n", min_host_ms);
            printf("  Host Execution Latency (Max)  : %.2f ms\\n", max_host_ms);
            printf("  Host Execution Latency (Avg)  : %.2f ms\\n", sum_host_ms / passed);
        }'''
assert target1 in content, "target1 not found"
content = content.replace(target1, '// Host RTT suppressed as requested; showing pure HW latency')

# 2. In single test summary:
target2 = 'printf("  Host Latency     : %.2f ms (round-trip UART elapsed time)\\n", g_tests[i].elapsed_ms);'
assert target2 in content, "target2 not found"
content = content.replace(target2, '// Host Latency suppressed')

# 3. In matrix table header: replace "Host Lat" column with "HW Lat (cyc)"
target3 = 'printf(" %-5s | %-3s | %-32s | %-10s | %-10s | %-16s | %s\\n",\n           "ID", "Cat", "Scenario / Description", "Status", "Host Lat", "HW Latency", "Remaining Gap / Notes");\n    printf("-------+-----+----------------------------------+------------+------------+------------------+---------------------------------------\\n");'
repl3 = 'printf(" %-5s | %-3s | %-36s | %-10s | %-20s | %s\\n",\n           "ID", "Cat", "Scenario / Description", "Status", "Hardware Latency", "Remaining Gap / Notes");\n    printf("-------+-----+--------------------------------------+------------+----------------------+---------------------------------------\\n");'
assert target3 in content, "target3 not found"
content = content.replace(target3, repl3)

# 4. In matrix table row:
target4 = 'printf(" %-5s | %-3s | %-32.32s | %-10s | %8.2fms | %-16.16s | %s\\n",\n               g_tests[i].id, g_tests[i].category, g_tests[i].name, st_str,\n               g_tests[i].elapsed_ms, hw_lat_str, note);'
repl4 = 'printf(" %-5s | %-3s | %-36.36s | %-10s | %-20.20s | %s\\n",\n               g_tests[i].id, g_tests[i].category, g_tests[i].name, st_str,\n               hw_lat_str, note);'
assert target4 in content, "target4 not found"
content = content.replace(target4, repl4)

with open('host/me_test_suite.c', 'w', encoding='utf-8') as f:
    f.write(content)

print("me_test_suite.c updated successfully!")
