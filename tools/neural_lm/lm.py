"""Word-level LSTM language model (tied input/output embeddings)."""
import torch, torch.nn as nn, collections, os
W = os.environ.get("NEURAL_LM_DIR", os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../build/neural_lm"))

def load_split(name):
    for line in open(f"{W}/data/{name}.txt"):
        src, text = line.rstrip("\n").split("\t")
        yield src, text.split(" ")

def build_vocab(size=20000):
    c = collections.Counter(t.lower() for _, toks in load_split("train") for t in toks)
    words = ["<pad>", "<s>", "<unk>"] + [w for w, _ in c.most_common(size)]
    return words

class LSTMLM(nn.Module):
    def __init__(self, vocab, emb=128, hidden=512, layers=1, dropout=0.3):
        super().__init__()
        self.emb = nn.Embedding(vocab, emb)
        self.rnn = nn.LSTM(emb, hidden, layers, batch_first=True, dropout=dropout if layers > 1 else 0)
        self.proj = nn.Linear(hidden, emb)
        self.drop = nn.Dropout(dropout)
        self.bias = nn.Parameter(torch.zeros(vocab))
    def forward(self, x, state=None):
        h, state = self.rnn(self.drop(self.emb(x)), state)
        h = self.drop(self.proj(h))
        return h @ self.emb.weight.t() + self.bias, state
