import re,os,glob,csv,collections
rx=re.compile(r'create\s+(?:or\s+replace\s+)?(?:function|procedure)\s+(?:"?(\w+)"?\s*\.\s*)?"?(\w+)"?\s*\(',re.I)
dq=re.compile(r'\bAS\s+(\$\w*\$)',re.I)
norm=lambda s:re.sub(r'\s+',' ',s).strip()
mig=collections.defaultdict(list)  # name -> [(file, normbody)]
for p in sorted(glob.glob('supabase/migrations/*.sql')):
    t=open(p,encoding='utf-8',errors='replace').read()
    for m in rx.finditer(t):
        d=dq.search(t,m.end(),m.end()+4000)
        if not d: continue
        tag=d.group(1); s=d.end(); e=t.find(tag,s)
        if e<0: continue
        mig[(m.group(1) or 'public').lower()+'.'+m.group(2).lower()].append((os.path.basename(p),norm(t[s:e])))
out=[]
fd='analysis-matrix/db-live/functions'
for f in sorted(os.listdir(fd)):
    name=f[:-4]; t=open(os.path.join(fd,f),encoding='utf-8').read()
    bodies=[]
    for d in re.finditer(r'AS (\$\w*\$)',t):
        tag=d.group(1); s=d.end(); e=t.find(tag,s); bodies.append(norm(t[s:e]))
    cand=mig.get(name.lower(),[])
    if not cand: st='live_only'; src=''
    else:
        match=[fn for fn,b in cand if b in bodies]
        if match and len(match)>0:
            last=cand[-1][0]
            st='matches_last' if match[-1]==last else 'matches_older'; src=match[-1]
            if st=='matches_older': src=match[-1]+' (last CREATE '+last+')'
        else: st='differs'; src='last CREATE '+cand[-1][0]
    out.append((name,st,src))
w=csv.writer(open('analysis-matrix/db-live/migration-match.csv','w',encoding='utf-8',newline='\n'),lineterminator='\n')
w.writerow(['function','status','migration']); w.writerows(out)
print(collections.Counter(s for _,s,_ in out))
d10=[r for r in out if r[1] in('differs','matches_older') and any(k in r[0] for k in('d10','promote','expand','claim','lexeme360','synonym','homograph','family','naob','job','pipeline','enrich','problem','bind_reviewed','semantic'))]
for r in d10: print(*r,sep=' | ')
