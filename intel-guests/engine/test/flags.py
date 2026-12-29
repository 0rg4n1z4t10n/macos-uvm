#!/usr/bin/env python3
"""flags.py FUNCTIONS SEED: assembly for flags.c, functions of random instructions that hand flags over jumps, calls, loops, stores and new pages. What Intel leaves
undefined isn't read, nor is the auxiliary carry, which the engine drops where it can't see who reads it."""
import random, sys

COUNT, SEED = int(sys.argv[1]), int(sys.argv[2])
r = random.Random(SEED)
R64 = ['rax', 'rcx', 'rdx', 'rbx', 'rsi', 'rdi', 'r8', 'r9', 'r10', 'r11', 'r12', 'r13']
R32 = ['eax', 'ecx', 'edx', 'ebx', 'esi', 'edi'] + [f'r{n}d' for n in range(8, 14)]
R16 = ['ax', 'cx', 'dx', 'bx', 'si', 'di'] + [f'r{n}w' for n in range(8, 14)]
R8 = ['al', 'cl', 'dl', 'bl', 'sil', 'dil'] + [f'r{n}b' for n in range(8, 14)]
SIZES = [('q', R64, 8), ('q', R64, 8), ('l', R32, 4), ('l', R32, 4), ('w', R16, 2), ('b', R8, 1)]
CONDITIONS = {'o': 'O', 'no': 'O', 'b': 'C', 'ae': 'C', 'e': 'Z', 'ne': 'Z', 'be': 'CZ', 'a': 'CZ', 's': 'S', 'ns': 'S', 'p': 'P', 'np': 'P', 'l': 'SO', 'ge': 'SO', 'le': 'ZSO', 'g': 'ZSO'}
ALL = frozenset('CZSOP')
out = []


class Function:
    def __init__(self, name, helper):
        self.name, self.helper, self.known, self.labels, self.open = name, helper, frozenset(), 0, []

    def say(self, *lines):
        out.extend('\t' + line for line in lines)

    def condition(self):
        fits = [c for c, needs in CONDITIONS.items() if set(needs) <= self.known]
        return r.choice(fits) if fits else None

    def memory(self):
        at = r.randrange(0, 120)
        return f'{at}(%rbp)' if r.random() < .8 else f'fresh+{(0 if self.helper else int(self.name[1:])) * 4096 + 8 * at}(%rip)'

    def operand(self, suffix, names):
        return f'${r.choice([0, 1, -1, 7, 16, 127, -128, r.randrange(-100, 100)])}' if r.random() < .3 else f'%{r.choice(names)}'

    def step(self):
        kind = r.random()
        suffix, names, size = r.choice(SIZES)
        a = r.choice(names)
        if kind < .34:
            op = r.choice(['add', 'sub', 'and', 'or', 'xor', 'cmp', 'cmp', 'test', 'test'] + (['adc', 'sbb'] if 'C' in self.known else []))
            place = r.random()
            if place < .2:
                self.say(f'{op}{suffix} {self.operand(suffix, names)}, {self.memory()}')
            elif place < .4 and op != 'test':
                self.say(f'{op}{suffix} {self.memory()}, %{a}')
            else:
                self.say(f'{op}{suffix} {self.operand(suffix, names)}, %{a}')
            self.known = ALL
        elif kind < .40:
            op = r.choice(['inc', 'dec'])
            self.say(f'{op}{suffix} %{a}' if r.random() < .8 else f'{op}{suffix} {self.memory()}')
            self.known |= frozenset('ZSOP')
        elif kind < .43:
            op = r.choice(['neg', 'not'])
            self.say(f'{op}{suffix} %{a}')
            self.known = ALL if op == 'neg' else self.known
        elif kind < .49:
            op, n = r.choice(['shl', 'shr', 'sar']), r.choice([1, 2, 3, 5, 7])
            if r.random() < .3:
                self.say(f'{op}{suffix} %cl, %{a}')
                self.known = frozenset()
            else:
                self.say(f'{op}{suffix} ${n}, %{a}')
                self.known = ALL if n == 1 else ALL - {'O'}
        elif kind < .51:
            op, n = r.choice(['rol', 'ror']), r.choice([1, 3, 7])
            self.say(f'{op}{suffix} ${n}, %{a}')
            self.known = self.known - {'O'} | (frozenset('CO') if n == 1 else frozenset('C'))
        elif kind < .53:
            self.say(f'imulq %{r.choice(R64)}, %{r.choice(R64)}')
            self.known = frozenset('CO')
        elif kind < .55:
            self.say(f'btl ${r.randrange(32)}, %{r.choice(R32)}')
            self.known = self.known & {'Z'} | {'C'}
        elif kind < .67:
            self.say(r.choice([f'mov{suffix} {self.memory()}, %{a}', f'mov{suffix} %{a}, {self.memory()}', f'movq %{r.choice(R64)}, %{r.choice(R64)}',
                               f'leaq {r.randrange(-50, 50)}(%{r.choice(R64)},%{r.choice(R64)},{r.choice([1, 2, 4, 8])}), %{r.choice(R64)}',
                               f'movzbl %{r.choice(R8)}, %{r.choice(R32)}', f'movsbl %{r.choice(R8)}, %{r.choice(R32)}']))
        elif kind < .74:
            c = self.condition()
            if c:
                self.say(r.choice([f'set{c} %{r.choice(R8)}', f'cmov{c}q %{r.choice(R64)}, %{r.choice(R64)}', f'cmov{c}l {self.memory()}, %{r.choice(R32)}', f'set{c} {self.memory()}']))
        elif kind < .86:
            c = self.condition()
            if c:
                label = f'L{self.name}_{self.labels}'
                self.labels += 1
                self.say(f'j{c} {label}')
                self.open.append([label, r.choice([1, 1, 2, 3, 5, 9, 14]), self.known])
        elif kind < .90:
            pushed = [r.choice(R64) for _ in range(r.randrange(2, 5))]
            self.say(*[f'pushq %{p}' for p in pushed])
            if r.random() < .4:
                self.say(f'movq %rsp, %{pushed[0]}', f'subq %rsp, %{pushed[0]}')
                self.known = ALL
            self.say(*[f'popq %{p}' for p in r.sample(R64, len(pushed))])
        elif kind < .93:
            if self.known == ALL:
                self.say('pushfq', 'popq %rax', 'andl $0x8c5, %eax')
        elif kind < .95:
            if frozenset('CZSP') <= self.known:
                self.say('lahf', 'andb $0xef, %ah')
                self.known = ALL
        elif not self.helper:
            callee, known = r.choice(helpers)
            self.say(f'callq {callee}')
            self.known = known

    def body(self, steps):
        for _ in range(steps):
            self.step()
            for o in self.open:
                o[1] -= 1
            while self.open and min(o[1] for o in self.open) <= 0:
                o = min(self.open, key=lambda o: o[1])
                self.open.remove(o)
                out.append(f'{o[0]}:')
                self.known &= o[2]
        for label, _, known in self.open:
            out.append(f'{label}:')
            self.known &= known
        self.open = []


helpers = []
out.append('\t.text')
for i in range(40):
    f = Function(f'h{i}', True)
    out.append(f'h{i}:')
    f.body(r.randrange(1, 7))
    out.append('\tretq')
    helpers.append((f.name, f.known))
for i in range(COUNT):
    f = Function(f'f{i}', False)
    out.append(f'f{i}:')
    f.say('pushq %rbx', 'pushq %rbp', 'pushq %r12', 'pushq %r13', 'pushq %r14', 'pushq %r15', 'movq %rdi, %r14', 'leaq 128(%rdi), %rbp', 'movl $3, %r15d',
          *[f'movq {8 * n}(%r14), %{name}' for n, name in enumerate(R64)])
    out.append(f'Lloop{i}:')
    f.body(r.randrange(4, 40))
    known = f.known
    f.say(*[f'set{c} {112 + n}(%r14)' for n, (c, needs) in enumerate([('b', 'C'), ('e', 'Z'), ('s', 'S'), ('o', 'O'), ('p', 'P')]) if needs in known])
    f.say('decl %r15d', f'jne Lloop{i}', *[f'movq %{name}, {8 * n}(%r14)' for n, name in enumerate(R64)], 'popq %r15', 'popq %r14', 'popq %r13', 'popq %r12', 'popq %rbp', 'popq %rbx', 'retq')
out.append('\t.p2align 3\n\t.globl _functions, functions\n_functions:\nfunctions:')
out.extend(f'\t.long f{i} - _functions' for i in range(COUNT))
out.append(f'\t.lcomm fresh, {(COUNT + 1) * 4096}')
print('\n'.join(out))
