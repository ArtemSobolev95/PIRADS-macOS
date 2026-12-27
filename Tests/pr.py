"""ctypes access to the plugin's C core, for the tests."""
import ctypes as C, numpy as np
L = C.CDLL('/tmp/prcore.so')
class Vec(C.Structure): _fields_=[(c,C.c_double) for c in 'xyz']
class Grid(C.Structure): _fields_=[('w',C.c_int),('h',C.c_int),('n',C.c_int)]+[(k,Vec) for k in('origin','ax','ay','az')]
class Measure(C.Structure): _fields_=[('voxels',C.c_long),('ml',C.c_double),('longAxis',C.c_double),('shortAxis',C.c_double),('slice',C.c_int),('a',Vec),('b',Vec),('centre',Vec)]
class Size(C.Structure): _fields_=[(k,C.c_double) for k in('tr','ap','cc')]
class Loc(C.Structure): _fields_=[('peripheral',C.c_double),('central',C.c_double),('outside',C.c_double),('sectors',C.c_uint64)]
class Mesh(C.Structure): _fields_=[('nv',C.c_int),('nt',C.c_int),('p',C.POINTER(C.c_float)),('n',C.POINTER(C.c_float)),('i',C.POINTER(C.c_int32))]
L.prnet_load.restype=C.c_void_p; L.pr_mesh_ml.restype=C.c_double; L.pr_ellipsoid_ml.restype=C.c_double
PROG=C.CFUNCTYPE(C.c_int,C.c_void_p,C.c_double)
def grid(shape,affine_lps):           # numpy arrays are [k][j][i]
    n,h,w=shape; A=np.asarray(affine_lps,float); v=lambda c:Vec(*A[:3,c])
    return Grid(w,h,n,v(3),v(0),v(1),v(2))
def u8(a): a=np.ascontiguousarray(a,'u1'); return a,a.ctypes.data_as(C.c_void_p)
def segment(net,im,g):
    im=np.ascontiguousarray(im,'f4'); lab=np.zeros(im.shape,'u1'); e=C.create_string_buffer(200)
    s=L.pr_segment(C.c_void_p(net),im.ctypes.data_as(C.c_void_p),C.byref(g),PROG(lambda c,f:0),None,lab.ctypes.data_as(C.c_void_p),e,200)
    return lab if s==0 else (s,e.value)
def measure(m,g): a,p=u8(m); r=Measure(); L.pr_measure(p,C.byref(g),C.byref(r)); return r
def size(m,g): a,p=u8(m); r=Size(); L.pr_gland_size(p,C.byref(g),C.byref(r)); return r
def locate(m,g,l,pg): a,p=u8(m); b,q=u8(l); r=Loc(); return L.pr_locate(p,C.byref(g),q,C.byref(pg),C.byref(r)),r
def mesh(m,g,step=.8,smooth=.8):
    a,p=u8(m); r=Mesh(); ok=L.pr_mesh(p,C.byref(g),C.c_double(step),C.c_double(smooth),C.byref(r))
    if not ok: return None
    out=(np.ctypeslib.as_array(r.p,(r.nv,3)).copy(),np.ctypeslib.as_array(r.n,(r.nv,3)).copy(),np.ctypeslib.as_array(r.i,(r.nt,3)).copy(),L.pr_mesh_ml(C.byref(r))); L.pr_mesh_free(C.byref(r)); return out
def load_net(p):
    e=C.create_string_buffer(200); h=L.prnet_load(p.encode(),e,200); assert h,e.value; return h
PART=['PZa','PZpl','PZpm','TZa','TZp','AS','CZ']
def sector_names(bits):
    o=[]
    for s in range(45):
        if bits>>s&1: o.append(f"{'R' if s%2==0 else 'L'} {['base','mid','apex'][s//14]} {PART[s//2%7]}" if s<42 else str(s))
    return o
