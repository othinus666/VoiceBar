import math, struct, wave
from pathlib import Path
for name, freq in [('A',440),('B',660)]:
    folder = Path('build') / name
    folder.mkdir(exist_ok=True)
    with wave.open(str(folder / 'プログラムの起動.wav'),'w') as w:
        w.setparams((1,2,48000,0,'NONE','NONE'))
        w.writeframes(b''.join(struct.pack('<h', round(1450*math.sin(2*math.pi*i*freq/48000)*math.sin(math.pi*i/12000)**2)) for i in range(12000)))
