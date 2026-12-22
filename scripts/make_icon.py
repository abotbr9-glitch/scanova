from PIL import Image, ImageDraw
S=1024
img=Image.new('RGB',(S,S),(10,28,58)); d=ImageDraw.Draw(img,'RGBA')
for y in range(S):
    t=y/S; d.line([(0,y),(S,y)],fill=(int(8+14*t),int(24+30*t),int(52+42*t)))
d.ellipse([212,152,812,872],fill=(16,62,105,160))
d.rounded_rectangle([332,212,692,812],radius=42,fill=(245,248,252))
d.polygon([(600,212),(692,304),(600,304)],fill=(198,219,235))
for i,(y,w,c) in enumerate([(398,250,(0,112,192)),(468,250,(120,148,175)),(608,250,(120,148,175)),(678,170,(120,148,175))]):
    d.rounded_rectangle([392,y,392+w,y+28],radius=14,fill=c)
d.rounded_rectangle([352,528,672,566],radius=19,fill=(0,205,235,90))
d.rounded_rectangle([352,540,672,556],radius=8,fill=(0,205,235))
C=(0,205,235); w=36
for x,y,sx,sy in [(132,132,1,1),(892,132,-1,1),(132,892,1,-1),(892,892,-1,-1)]:
    d.line([(x,y),(x+sx*168,y)],fill=C,width=w); d.line([(x,y),(x,y+sy*168)],fill=C,width=w)
img.save('Scanova/Assets.xcassets/AppIcon.appiconset/icon.png')
print('icon written')
