/* _zdos: descriptors handed to another program (multiprocessing's
   spawn): share(fd) gives a token, claim(token) a descriptor there */
#include "Python.h"
#include <unistd.h>

static PyObject *zdos_share(PyObject *self, PyObject *arg) {
    int fd = PyLong_AsInt(arg);
    if (fd == -1 && PyErr_Occurred()) return NULL;
    unsigned int token = zdos_fd_share(fd);
    if (token == 0) return PyErr_SetFromErrno(PyExc_OSError);
    return PyLong_FromUnsignedLong(token);
}

static PyObject *zdos_claim(PyObject *self, PyObject *arg) {
    unsigned long token = PyLong_AsUnsignedLong(arg);
    if (token == (unsigned long)-1 && PyErr_Occurred()) return NULL;
    int fd = zdos_fd_claim((unsigned int)token);
    if (fd < 0) return PyErr_SetFromErrno(PyExc_OSError);
    return PyLong_FromLong(fd);
}

static PyMethodDef zdos_methods[] = {
    {"share", zdos_share, METH_O, "share(fd) -> token: the descriptor for another program, which claims it once"},
    {"claim", zdos_claim, METH_O, "claim(token) -> fd: a descriptor another program shared"},
    {NULL, NULL, 0, NULL},
};

static PyModuleDef_Slot zdos_slots[] = {
    {Py_mod_multiple_interpreters, Py_MOD_PER_INTERPRETER_GIL_SUPPORTED},
    {Py_mod_gil, Py_MOD_GIL_NOT_USED},
    {0, NULL},
};

static struct PyModuleDef zdos_module = {
    PyModuleDef_HEAD_INIT, "_zdos", NULL, 0, zdos_methods, zdos_slots, NULL, NULL, NULL,
};

PyMODINIT_FUNC PyInit__zdos(void) {
    return PyModuleDef_Init(&zdos_module);
}
