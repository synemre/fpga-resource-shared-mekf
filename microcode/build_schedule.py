"""Compile the captured topology to microcode; golden values never enter ROM."""
from dataclasses import dataclass
from fractions import Fraction
from pathlib import Path
import argparse
import json
import re

ROOT=Path(__file__).resolve().parent

@dataclass
class Signal:
    words:list
    rows:int
    cols:int
    fraction:int
    signed:bool=True

def build():
    topology = json.loads((ROOT / 'topology.json').read_text())
    inventory = topology['scopes']
    formats = topology['formats']
    blocks={b['sid']:b for scope in ['scope_1232','scope_1330'] for b in inventory[scope]}
    scopes={b['sid']:scope for scope in ['scope_1232','scope_1330'] for b in inventory[scope]}
    tags={(scopes[b['sid']],b['parameters']['GotoTag']):b['inputs'][0]['sourceSID'].split(':')[-1]
          for b in blocks.values() if b['type']=='Goto'}
    cache={};instructions=[];next_address=0;constants={}
    def allocate(count=1):
        nonlocal next_address
        result=list(range(next_address,next_address+count));next_address+=count
        assert next_address<=2048
        return result
    for sid in ['1233','1234','1235','1236','1237','1238']:
        f=formats[sid];n=f['wordsPerTransaction']
        cache[sid]=Signal(allocate(n),6 if n==36 else n,6 if n==36 else 1,f['fractionLength'],f['signed'])
    assert next_address==83
    for sid in ['1334','1335','1336','1586']:
        f=formats[sid];n=f['wordsPerTransaction']
        cache[sid]=Signal(allocate(n),3 if n in (3,9) else 1,3 if n==9 else 1,f['fractionLength'],f['signed'])
    assert next_address==99
    def literal(value):
        value &= 0xffffffff
        if value not in constants:
            addr=allocate()[0];constants[value]=addr
            instructions.append(dict(kind=3,op=0,a=0,b=0,acc=0,dst=addr,af=0,bf=0,rf=0,asign=0,bsign=0,rsign=0,sub=0,floor=0,imm=value,sid='constant'))
        return constants[value]
    zero=literal(0)
    def emit(sid,op,aa,bb,acc,dst,af,bf,rf,asign,bsign,rsign,sub=0,kind=0,floor=0):
        instructions.append(dict(kind=kind,op=op,a=aa,b=bb,acc=acc,dst=dst,af=af,bf=bf,rf=rf,asign=int(asign),bsign=int(bsign),rsign=int(rsign),sub=sub,floor=floor,imm=0,sid=sid))
    def evaluate(sid):
        if sid in cache:return cache[sid]
        if sid in ['1331','1332','1333']:
            result=evaluate({'1331':'1287','1332':'1234','1333':'1313'}[sid]);cache[sid]=result;return result
        block=blocks[sid];p=block['parameters'];kind=block['type']
        args=[evaluate(v['sourceSID'].split(':')[-1]) for v in sorted(block['inputs'],key=lambda v:v['inputPort'])]
        if kind=='From':result=evaluate(tags[(scopes[sid],p['GotoTag'])])
        elif kind=='Constant':
            f=formats[sid];expr=p['Value']
            if expr.startswith('eye('):
                n=int(re.findall(r'\d+',expr)[0]);values=[int(row==col)*(1<<f['fractionLength']) for col in range(n) for row in range(n)];rows=cols=n
            elif expr.startswith('zeros('):
                dims=list(map(int,re.findall(r'\d+',expr)));rows,cols=dims;values=[0]*(rows*cols)
            else:
                value=Fraction(expr)*(1<<f['fractionLength']);assert value.denominator==1;values=[int(value)];rows=cols=1
            result=Signal([literal(v) for v in values],rows,cols,f['fractionLength'],f['signed'])
        elif kind=='Selector':
            a=args[0];indices=[[int(v)-1 for v in re.findall(r'\d+',s)] for s in p['IndexParamArray']]
            for dim,option in enumerate(p['IndexOptionArray']):
                if option=='Select all':indices[dim]=list(range(len(a.words) if len(indices)==1 else (a.rows,a.cols)[dim]))
            assert p['IndexMode']=='One-based'
            if len(indices)==1:result=Signal([a.words[v] for v in indices[0]],len(indices[0]),1,a.fraction,a.signed)
            else:
                ri,ci=indices;result=Signal([a.words[r+c*a.rows] for c in ci for r in ri],len(ri),len(ci),a.fraction,a.signed)
        elif kind=='Concatenate':
            assert len({(a.fraction,a.signed) for a in args})==1
            f=args[0].fraction;s=args[0].signed
            if p['Mode']=='Vector':
                words=[v for a in args for v in a.words];result=Signal(words,len(words),1,f,s)
            elif p['ConcatenateDimension']=='2':
                assert len({a.rows for a in args})==1
                result=Signal([v for a in args for v in a.words],args[0].rows,sum(a.cols for a in args),f,s)
            else:
                assert len({a.cols for a in args})==1
                result=Signal([a.words[r+c*a.rows] for c in range(args[0].cols) for a in args for r in range(a.rows)],sum(a.rows for a in args),args[0].cols,f,s)
        elif kind=='Math':
            assert p['Operator']=='transpose';a=args[0]
            result=Signal([a.words[r+c*a.rows] for r in range(a.rows) for c in range(a.cols)],a.cols,a.rows,a.fraction,a.signed)
        else:
            fmt=formats[sid];f=fmt['fractionLength'];signed=fmt['signed'];a=args[0]
            assert kind=='Switch' or p.get('SaturateOnIntegerOverflow','on')=='on'
            assert p.get('RndMeth','Zero') in ('Zero','Floor')
            rows,cols=a.rows,a.cols
            if kind=='Reciprocal':
                assert a.signed and a.fraction+f==30 and len(a.words)==1 and signed
                x=allocate()[0];y=allocate()[0];t=allocate()[0];c=allocate()[0];dest=allocate()
                one=literal(1<<30);two=literal(2<<30)
                emit(sid,0,a.words[0],zero,zero,x,a.fraction,0,30,True,False,False,kind=2)
                current=one
                for iteration in range(4):
                    emit(sid,0,x,current,zero,t,30,30,30,False,False,False)
                    emit(sid,1,two,t,zero,c,30,30,30,False,False,False,sub=1)
                    emit(sid,0,current,c,zero,y,30,30,30,False,False,False)
                    current=y
                emit(sid,1,y,zero,zero,dest[0],30,0,f,False,False,True,kind=2)
            elif kind=='Switch':
                true,flag,false=args
                assert p['Criteria']=='u2 > Threshold' and p['Threshold']=='0.5'
                assert true.signed==false.signed==signed
                converted=[]
                for branch in [true,false]:
                    if branch.fraction!=f:
                        # Source Switch uses Floor/Wrap. A right shift of signed32
                        # to signed32 cannot overflow; saturating conversion is
                        # therefore identical on this proven input range.
                        assert branch.fraction>f and signed
                        addresses=allocate(len(branch.words))
                        for source,dd in zip(branch.words,addresses):emit(sid,2,source,zero,zero,dd,branch.fraction,0,f,signed,False,signed,floor=1)
                        branch=Signal(addresses,branch.rows,branch.cols,f,signed)
                    converted.append(branch)
                true,false=converted
                assert len(true.words)==len(false.words)
                dest=allocate(len(true.words));rows,cols=true.rows,true.cols
                for aa,bb,dd in zip(true.words,false.words,dest):emit(sid,1,aa,bb,flag.words[0],dd,f,f,f,signed,signed,signed,kind=3)
            elif kind in ('Gain','UnaryMinus','Sqrt','Sum'):
                dest=allocate(len(a.words))
                if kind=='Gain':
                    gain=Fraction(p['Gain']);assert gain.denominator in (1,2)
                    ga=literal(gain.numerator)
                    for aa,dd in zip(a.words,dest):emit(sid,0,aa,ga,zero,dd,a.fraction,int(gain.denominator==2),f,a.signed,True,signed)
                elif kind=='UnaryMinus':
                    for aa,dd in zip(a.words,dest):emit(sid,1,zero,aa,zero,dd,0,a.fraction,f,True,a.signed,signed,sub=1)
                elif kind=='Sqrt':
                    assert p['Operator']=='rSqrt' and p['Iterations']=='4'
                    assert a.fraction==24 and not signed and f in (24,28)
                    for aa,dd in zip(a.words,dest):emit(sid,0,aa,zero,zero,dd,a.fraction,0,f,a.signed,True,signed,kind=1,floor=1)
                else:
                    b=args[1];assert (a.rows,a.cols)==(b.rows,b.cols),(sid,(a.rows,a.cols),(b.rows,b.cols))
                    signs=p['Inputs'].replace('|','');signs='++' if signs=='2' else signs
                    if signs=='-+':a,b=b,a;signs='+-'
                    assert signs in ('++','+-')
                    for aa,bb,dd in zip(a.words,b.words,dest):emit(sid,1,aa,bb,zero,dd,a.fraction,b.fraction,f,a.signed,b.signed,signed,sub=int(signs=='+-'))
            elif kind in ('Product','DotProduct'):
                b=args[1]
                if kind=='DotProduct':pairs=[list(zip(a.words,b.words))];rows,cols=1,1
                elif p['Multiplication']=='Matrix(*)' and len(a.words)>1 and len(b.words)>1:
                    assert a.cols==b.rows
                    pairs=[[(a.words[r+k*a.rows],b.words[k+c*b.rows]) for k in range(a.cols)] for c in range(b.cols) for r in range(a.rows)]
                    rows,cols=a.rows,b.cols
                else:
                    aw,bw=a.words,b.words
                    if len(aw)==1:aw=aw*len(bw)
                    if len(bw)==1:bw=bw*len(aw)
                    assert len(aw)==len(bw)
                    pairs=[[(aa,bb)] for aa,bb in zip(aw,bw)]
                    rows,cols=(b.rows,b.cols) if len(a.words)==1 else (a.rows,a.cols)
                dest=allocate(len(pairs))
                for terms,dd in zip(pairs,dest):
                    for index,(aa,bb) in enumerate(terms):
                        emit(sid,3,aa,bb,zero if index==0 else dd,dd,a.fraction,b.fraction,f,a.signed,b.signed,signed)
            else:raise ValueError((sid,kind))
            result=Signal(dest,rows,cols,f,signed)
        cache[sid]=result;return result
    # Compiling all probes preserves observable intermediates for exact checking.
    for sid in formats:evaluate(sid)
    outputs=cache['1587'].words+cache['1588'].words+cache['1589'].words
    assert len(outputs)==43
    fields=[('imm',32),('a',11),('b',11),('acc',11),('dst',11),('af',5),('bf',5),('rf',5),('asign',1),('bsign',1),('rsign',1),('sub',1),('floor',1),('op',2),('kind',2)]
    packed=[]
    for ins in instructions:
        value=0;offset=0
        for key,width in fields:
            assert 0<=ins[key]<(1<<width),(key,ins)
            value|=ins[key]<<offset;offset+=width
        packed.append(value)
    depth=1<<(len(packed)-1).bit_length()
    lines=['library ieee;','use ieee.std_logic_1164.all;','use ieee.numeric_std.all;','package mekf_program_pkg is',
           f'  constant PROGRAM_LENGTH : natural := {len(packed)};',f'  constant MEMORY_WORDS : natural := {next_address};',
           '  subtype instruction_t is std_logic_vector(127 downto 0);',f'  type program_t is array(0 to {depth-1}) of instruction_t;',
           '  constant PROGRAM : program_t := (']
    lines += [f'    {i} => x"{value:032X}",' for i,value in enumerate(packed)]
    lines+=['    others => (others => \'0\'));','  type output_map_t is array(0 to 42) of natural range 0 to 2047;',
            '  constant OUTPUT_MAP : output_map_t := ('+', '.join(map(str,outputs))+');','end package;']
    return '\n'.join(lines) + '\n', instructions


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description="Rebuild and verify the supplied MEKF program.")
    parser.add_argument("--output-dir", type=Path, help="Write ROM and decoded schedule to a new directory")
    args = parser.parse_args()
    rom, instructions = build()
    raw = rom.encode("ascii")
    if raw != (ROOT / "mekf_program_pkg.vhd").read_bytes():
        raise SystemExit("FAIL: rebuilt ROM package differs from released VHDL")
    if args.output_dir:
        args.output_dir.mkdir(parents=True, exist_ok=False)
        (args.output_dir / "mekf_program_pkg.vhd").write_bytes(raw)
        (args.output_dir / "instructions.json").write_text(json.dumps(instructions, indent=2) + "\n")
    print(f"PASS: regenerated {len(instructions)} instructions and the output map byte for byte")
