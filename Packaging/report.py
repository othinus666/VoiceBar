from pathlib import Path
import statistics,sys
data = Path(sys.argv[1]).read_text().splitlines()
print(data[0])
rows = [line.split() for line in data[1:]]
def seconds(t):
    a = 0
    for v in t.split(':'):
        a = a * 60 + float(v)
    return a
elapsed = int(rows[-1][0])-int(rows[0][0])
cpu = [float(r[1]) for r in rows]
rss = [int(r[2])/1024 for r in rows]
print(f'{len(rows)} samples, {elapsed}s')
print('CPU mean / peak %', statistics.mean(cpu),max(cpu))
print('CPU time delta %',100*(seconds(rows[-1][-1])-seconds(rows[0][-1]))/elapsed)
print('RSS mean / peak MiB', statistics.mean(rss),max(rss))
assert elapsed >= 600 and len(rows) == 121
