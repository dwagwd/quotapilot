import sys,json
def add(rows, path='Sources/UsageCore/TrayLocalization.swift'):
    s=open(path).read()
    def sw(v): return v.replace('\\','\\\\').replace('"','\\"')
    out=''
    for k,v in rows.items():
        assert set(v)=={"en","zh-Hant","zh-Hans","ja","ko","es","fr","de","pt-BR","it"},k
        out+='    "%s": [%s],\n'%(k,", ".join('"%s": "%s"'%(l,sw(t)) for l,t in v.items()))
    i=s.rindex(']')
    open(path,'w').write(s[:i]+out+s[i:])
