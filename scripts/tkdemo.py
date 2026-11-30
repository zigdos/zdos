# PYTHON C:\SCRIPTS\TKDEMO.PY: a window of Tk controls to try by hand.
# Every action shows in the line at the bottom and in the log on the
# right. Needs Python's tkinter and Tcl/Tk.

import time
import tkinter as tk
from tkinter import messagebox, ttk

root = tk.Tk()
root.title("Python Tk demo - Tk %s" % tk.TkVersion)
root.geometry("760x520")

status = tk.StringVar(value="Ready")


def log(msg):
    status.set(msg)
    logbox.insert("end", time.strftime("%H:%M:%S ") + msg)
    logbox.see("end")


# MENU

menu = tk.Menu(root)
filemenu = tk.Menu(menu, tearoff=False)
filemenu.add_command(label="Say hello", command=lambda: log("menu: hello"))
filemenu.add_separator()
filemenu.add_command(label="Quit", command=root.destroy)
menu.add_cascade(label="File", menu=filemenu)
helpmenu = tk.Menu(menu, tearoff=False)
helpmenu.add_command(label="About", command=lambda: messagebox.showinfo(
    "About", "Tk %s, Tcl %s" % (tk.TkVersion, tk.TclVersion)))
menu.add_cascade(label="Help", menu=helpmenu)
root.config(menu=menu)

notebook = ttk.Notebook(root)
notebook.grid(row=0, column=0, sticky="nsew", padx=6, pady=6)
side = tk.Frame(root)
side.grid(row=0, column=1, sticky="nsew", padx=6, pady=6)
tk.Label(root, textvariable=status, anchor="w", relief="sunken").grid(
    row=1, column=0, columnspan=2, sticky="ew")
root.columnconfigure(0, weight=3)
root.columnconfigure(1, weight=1)
root.rowconfigure(0, weight=1)

tk.Label(side, text="Log").pack(anchor="w")
logbox = tk.Listbox(side, width=30)
logbox.pack(fill="both", expand=True)
tk.Button(side, text="Clear log", command=lambda: logbox.delete(0, "end")).pack(fill="x")

# INPUT

page = ttk.Frame(notebook, padding=8)
notebook.add(page, text="Input")
tk.Label(page, text="Name:").grid(row=0, column=0, sticky="w")
name = tk.Entry(page, width=30)
name.grid(row=0, column=1, sticky="w")
name.insert(0, "ZDOS")
name.bind("<Return>", lambda e: log("entry: " + name.get()))


def greet():
    log("button: hello, " + (name.get() or "nobody"))


tk.Button(page, text="Greet", command=greet).grid(row=0, column=2, padx=4)

check_a = tk.BooleanVar(value=True)
check_b = tk.BooleanVar()
tk.Checkbutton(page, text="Option A", variable=check_a,
               command=lambda: log("A = %s" % check_a.get())).grid(row=1, column=1, sticky="w")
tk.Checkbutton(page, text="Option B", variable=check_b,
               command=lambda: log("B = %s" % check_b.get())).grid(row=2, column=1, sticky="w")

color = tk.StringVar(value="red")
row = tk.Frame(page)
row.grid(row=3, column=1, sticky="w")
for c in ("red", "green", "blue"):
    tk.Radiobutton(row, text=c, value=c, variable=color,
                   command=lambda: log("radio: " + color.get())).pack(side="left")

tk.Label(page, text="Number:").grid(row=4, column=0, sticky="w")
spin = tk.Spinbox(page, from_=0, to=100, width=6,
                  command=lambda: log("spinbox: " + spin.get()))
spin.grid(row=4, column=1, sticky="w")

tk.Label(page, text="Fruit:").grid(row=5, column=0, sticky="w")
combo = ttk.Combobox(page, values=["apple", "banana", "cherry"], state="readonly")
combo.grid(row=5, column=1, sticky="w")
combo.bind("<<ComboboxSelected>>", lambda e: log("combo: " + combo.get()))

tk.Label(page, text="Level:").grid(row=6, column=0, sticky="w")
progress = ttk.Progressbar(page, length=200, maximum=100)
scale = tk.Scale(page, from_=0, to=100, orient="horizontal", length=200,
                 command=lambda v: (progress.config(value=float(v)), status.set("scale: " + v)))
scale.grid(row=6, column=1, sticky="w")
progress.grid(row=7, column=1, sticky="w", pady=4)


def ask():
    if messagebox.askyesno("Question", "Do you like this demo?"):
        log("dialog: yes")
    else:
        log("dialog: no")


tk.Button(page, text="Ask a question...", command=ask).grid(row=8, column=1, sticky="w", pady=6)

# TEXT

page = ttk.Frame(notebook, padding=8)
notebook.add(page, text="Text")
text = tk.Text(page, wrap="word", undo=True, height=12)
bar = tk.Scrollbar(page, command=text.yview)
text.config(yscrollcommand=bar.set)
text.grid(row=0, column=0, columnspan=3, sticky="nsew")
bar.grid(row=0, column=3, sticky="ns")
page.rowconfigure(0, weight=1)
page.columnconfigure(0, weight=1)
text.insert("1.0", "Type here. Ctrl+Z undoes.\nUnicode: äöü €, Ω\n")
text.tag_configure("big", font=("TkDefaultFont", 14, "bold"))
text.insert("end", "A bold line\n", "big")


def count():
    body = text.get("1.0", "end-1c")
    log("text: %d characters, %d words" % (len(body), len(body.split())))


tk.Button(page, text="Count", command=count).grid(row=1, column=0, sticky="w", pady=4)
tk.Button(page, text="Upper case", command=lambda: (
    text.replace("1.0", "end-1c", text.get("1.0", "end-1c").upper()), log("text: upper case"))
).grid(row=1, column=1, sticky="w")
items = tk.Listbox(page, height=4, selectmode="extended")
for i in range(20):
    items.insert("end", "Item %d" % i)
items.grid(row=2, column=0, columnspan=2, sticky="ew")
items.bind("<<ListboxSelect>>", lambda e: log(
    "list: " + ", ".join(items.get(i) for i in items.curselection())))

# DRAW

page = ttk.Frame(notebook, padding=8)
notebook.add(page, text="Draw")
canvas = tk.Canvas(page, background="white", width=420, height=300)
canvas.pack(fill="both", expand=True)
canvas.create_text(10, 10, anchor="nw", text="Drag with the left button; right click drops a ball")
last = [None]


def press(e):
    last[0] = (e.x, e.y)


def drag(e):
    if last[0]:
        canvas.create_line(*last[0], e.x, e.y, fill=color.get(), width=3, capstyle="round")
    last[0] = (e.x, e.y)
    status.set("mouse %d, %d" % (e.x, e.y))


balls = []


def drop(e):
    balls.append([canvas.create_oval(e.x - 10, e.y - 10, e.x + 10, e.y + 10, fill=color.get()), 0.0])
    log("ball at %d, %d" % (e.x, e.y))


def tick():
    # Falling balls, 25 frames a second:
    h = canvas.winfo_height()
    for b in balls:
        x0, y0, x1, y1 = canvas.coords(b[0])
        b[1] = -b[1] * 0.8 if y1 >= h and b[1] > 0 else b[1] + 1.5
        canvas.move(b[0], 0, min(b[1], h - y1) if b[1] > 0 else b[1])
    root.after(40, tick)


canvas.bind("<ButtonPress-1>", press)
canvas.bind("<B1-Motion>", drag)
canvas.bind("<ButtonPress-3>", drop)
tk.Button(page, text="Clear", command=lambda: (canvas.delete("all"), balls.clear())).pack(anchor="w")

# CLOCK

clock = tk.Label(side, font=("TkFixedFont", 16))
clock.pack(pady=4)


def tick_clock():
    clock.config(text=time.strftime("%H:%M:%S"))
    root.after(500, tick_clock)


root.bind("<Key>", lambda e: status.set("key %r (%s)" % (e.char, e.keysym)))
tick()
tick_clock()
log("started")
root.mainloop()
