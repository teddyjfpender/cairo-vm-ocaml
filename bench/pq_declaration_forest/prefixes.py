"""Emit fixed suite frame prefixes for contract/state global contexts and storage owners."""
def build(suite):
    fixed=list(b"PSTC/H/v1\0" + b"PSTC\0\x01" + suite.to_bytes(2, "big") + bytes.fromhex("002001000001"))
    global_rows=[]
    for op in range(7):
        global_rows.extend(fixed+[op,4 if op==6 else 2]+[0]*32)
    rom="func global_rows() {\n"+''.join(f"    dw {i};\n" for i in global_rows)+"    ret;\n}\n"
    cls=[]
    for op in range(9): cls.extend(fixed+[op,3]+[0]*32)
    rom+="func class_rows() {\n"+''.join(f"    dw {i};\n" for i in cls)+"    ret;\n}\n"
    data=[]
    for op in range(4):
        data.extend(map(str,fixed+[op,1]))
        data.extend(f"owner[{i}]" for i in range(32))
    result="func storage_rows(owner: felt*) -> (base: felt*) {\n    tempvar base: felt* = new (\n"
    result+="\n".join("        "+", ".join(data[i:i+8])+"," for i in range(0,len(data),8))
    return rom+result+"\n    );\n    return (base=base);\n}\n"
